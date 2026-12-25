using System.Globalization;
using System.IO.Compression;
using System.Text;
using System.Text.RegularExpressions;
using System.Xml;
using System.Xml.Linq;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

/// <summary>
/// Pure-.NET readers and atomic writers for RTF, AbiWord (ABW/ZABW), Tab-Delimited (TSV),
/// VisiCalc DIF, Symbolic Link (SYLK/SLK), Gnumeric (GNUMERIC), and OOXML VBA macro inspection.
/// </summary>
internal static class CoreOfficeFormatsService
{
    private const int MaxStreamBytes = 16 * 1024 * 1024;
    private static readonly XNamespace Gnm = "http://www.gnumeric.org/v10.dtd";

    // ==================== 1. Native RTF Writer ====================

    internal static void SaveRtf(string outputPath, string markup)
    {
        ValidateWritePath(outputPath);
        var sb = new StringBuilder();
        sb.Append(@"{\rtf1\ansi\ansicpg1252\deff0{\fonttbl{\f0 Segoe UI;}{\f1 Consolas;}}");
        sb.AppendLine();
        sb.Append(@"\viewkind4\uc1\pard\f0\fs22 ");

        var lines = (markup ?? "").Replace("\r\n", "\n", StringComparison.Ordinal).Replace('\r', '\n').Split('\n');
        foreach (var raw in lines)
        {
            var trimmed = raw.Trim();
            if (trimmed.Length == 0)
            {
                sb.AppendLine(@"\par");
                continue;
            }

            if (trimmed.StartsWith("### ", StringComparison.Ordinal))
            {
                sb.Append(@"\pard\sa120\b\fs26 ");
                AppendRtfEscaped(sb, trimmed[4..]);
                sb.AppendLine(@"\b0\fs22\par");
            }
            else if (trimmed.StartsWith("## ", StringComparison.Ordinal))
            {
                sb.Append(@"\pard\sa140\b\fs30 ");
                AppendRtfEscaped(sb, trimmed[3..]);
                sb.AppendLine(@"\b0\fs22\par");
            }
            else if (trimmed.StartsWith("# ", StringComparison.Ordinal))
            {
                sb.Append(@"\pard\sa180\b\fs36 ");
                AppendRtfEscaped(sb, trimmed[2..]);
                sb.AppendLine(@"\b0\fs22\par");
            }
            else if (trimmed.StartsWith("- ", StringComparison.Ordinal) || trimmed.StartsWith("* ", StringComparison.Ordinal))
            {
                sb.Append(@"\pard\li360\sa60 \bullet  ");
                AppendRtfInlineRuns(sb, trimmed[2..]);
                sb.AppendLine(@"\par");
            }
            else if (trimmed.StartsWith('|') && trimmed.EndsWith('|'))
            {
                var cells = trimmed.Trim('|').Split('|').Select(c => c.Trim()).ToArray();
                if (cells.All(c => c.Length > 0 && c.All(ch => ch == '-' || ch == ':'))) continue;
                sb.Append(@"\pard\sa60 ");
                AppendRtfEscaped(sb, string.Join("   |   ", cells));
                sb.AppendLine(@"\par");
            }
            else
            {
                sb.Append(@"\pard\sa100 ");
                AppendRtfInlineRuns(sb, trimmed);
                sb.AppendLine(@"\par");
            }
        }

        sb.Append('}');
        WriteAtomicText(outputPath, sb.ToString(), new UTF8Encoding(false));
    }

    private static void AppendRtfInlineRuns(StringBuilder sb, string text)
    {
        var i = 0;
        while (i < text.Length)
        {
            if (i + 3 < text.Length && text[i] == '*' && text[i + 1] == '*')
            {
                var end = text.IndexOf("**", i + 2, StringComparison.Ordinal);
                if (end > i + 2)
                {
                    sb.Append(@"\b ");
                    AppendRtfEscaped(sb, text[(i + 2)..end]);
                    sb.Append(@"\b0 ");
                    i = end + 2;
                    continue;
                }
            }
            if (text[i] == '*')
            {
                var end = text.IndexOf('*', i + 1);
                if (end > i + 1)
                {
                    sb.Append(@"\i ");
                    AppendRtfEscaped(sb, text[(i + 1)..end]);
                    sb.Append(@"\i0 ");
                    i = end + 1;
                    continue;
                }
            }
            AppendRtfChar(sb, text[i]);
            i++;
        }
    }

    private static void AppendRtfEscaped(StringBuilder sb, string s)
    {
        foreach (var ch in s) AppendRtfChar(sb, ch);
    }

    private static void AppendRtfChar(StringBuilder sb, char ch)
    {
        if (ch is '\\' or '{' or '}')
        {
            sb.Append('\\').Append(ch);
        }
        else if (ch >= 0x20 && ch <= 0x7E)
        {
            sb.Append(ch);
        }
        else if (ch == '\t')
        {
            sb.Append(@"\tab ");
        }
        else
        {
            sb.Append(@"\u").Append((short)ch).Append('?');
        }
    }

    // ==================== 2. AbiWord (.abw / .zabw) ====================

    internal static string ReadAbiWordAsMarkup(Stream stream, bool isGzip)
    {
        if (!stream.CanRead || !stream.CanSeek)
            throw new ReaderException("A readable, seekable stream is required.");
        if (stream.Length > MaxStreamBytes)
            throw new ReaderException("AbiWord file exceeds 16 MB limit.");

        var pos = stream.Position;
        try
        {
            stream.Position = 0;
            Span<byte> hdr = stackalloc byte[2];
            var read = stream.Read(hdr);
            stream.Position = 0;

            using var gz = (isGzip || (read == 2 && FolioFormatRegistry.LooksLikeGzip(hdr)))
                ? new GZipStream(stream, CompressionMode.Decompress, leaveOpen: true)
                : null;
            Stream source = gz is not null ? gz : stream;

            var xrSettings = new XmlReaderSettings
            {
                DtdProcessing = DtdProcessing.Prohibit,
                XmlResolver = null,
                MaxCharactersInDocument = MaxStreamBytes,
            };
            using var xr = XmlReader.Create(source, xrSettings);
            var doc = XDocument.Load(xr, LoadOptions.None);

            var sb = new StringBuilder();
            foreach (var p in doc.Descendants().Where(e => e.Name.LocalName == "p"))
            {
                var style = ((string?)p.Attribute("style") ?? "").ToLowerInvariant();
                var text = string.Concat(p.Nodes().OfType<XText>().Select(t => t.Value).Concat(
                    p.Elements().Select(c => c.Value))).Trim();
                if (text.Length == 0) continue;

                if (style.Contains("heading 1", StringComparison.Ordinal)) sb.Append("# ").AppendLine(text).AppendLine();
                else if (style.Contains("heading 2", StringComparison.Ordinal)) sb.Append("## ").AppendLine(text).AppendLine();
                else if (style.Contains("heading 3", StringComparison.Ordinal)) sb.Append("### ").AppendLine(text).AppendLine();
                else if (style.Contains("list", StringComparison.Ordinal) || style.Contains("bullet", StringComparison.Ordinal))
                    sb.Append("- ").AppendLine(text);
                else sb.AppendLine(text).AppendLine();
            }
            var result = sb.ToString().Trim();
            return result.Length > 0 ? result : "# Empty AbiWord Document";
        }
        catch (Exception ex) when (ex is InvalidDataException or XmlException)
        {
            throw new ReaderException("AbiWord document is invalid or damaged.");
        }
        finally
        {
            stream.Position = pos;
        }
    }

    internal static void SaveAbiWord(string outputPath, string markup, bool isGzip)
    {
        ValidateWritePath(outputPath);
        XNamespace abw = "http://www.abisource.com/awml.dtd";
        var section = new XElement(abw + "section");
        var lines = (markup ?? "").Replace("\r\n", "\n", StringComparison.Ordinal).Split('\n');
        foreach (var raw in lines)
        {
            var trimmed = raw.Trim();
            if (trimmed.Length == 0) continue;
            if (trimmed.StartsWith("### ", StringComparison.Ordinal))
                section.Add(new XElement(abw + "p", new XAttribute("style", "Heading 3"), trimmed[4..]));
            else if (trimmed.StartsWith("## ", StringComparison.Ordinal))
                section.Add(new XElement(abw + "p", new XAttribute("style", "Heading 2"), trimmed[3..]));
            else if (trimmed.StartsWith("# ", StringComparison.Ordinal))
                section.Add(new XElement(abw + "p", new XAttribute("style", "Heading 1"), trimmed[2..]));
            else if (trimmed.StartsWith("- ", StringComparison.Ordinal) || trimmed.StartsWith("* ", StringComparison.Ordinal))
                section.Add(new XElement(abw + "p", new XAttribute("style", "Bullet List"), trimmed[2..]));
            else
                section.Add(new XElement(abw + "p", new XAttribute("style", "Normal"), trimmed));
        }

        var doc = new XDocument(
            new XDeclaration("1.0", "utf-8", null),
            new XElement(abw + "abiword",
                new XAttribute("template", "false"),
                new XAttribute("version", "2.9.2"),
                section));

        var dir = Path.GetDirectoryName(Path.GetFullPath(outputPath)) ?? ".";
        Directory.CreateDirectory(dir);
        var tmp = Path.Combine(dir, $".makaw-abw-{Guid.NewGuid():N}.tmp");
        try
        {
            using (var fs = new FileStream(tmp, FileMode.Create, FileAccess.ReadWrite, FileShare.None))
            {
                if (isGzip)
                {
                    using var gz = new GZipStream(fs, CompressionLevel.Optimal, leaveOpen: false);
                    using var xw = XmlWriter.Create(gz, new XmlWriterSettings { Encoding = new UTF8Encoding(false), Indent = true });
                    doc.Save(xw);
                }
                else
                {
                    using var xw = XmlWriter.Create(fs, new XmlWriterSettings { Encoding = new UTF8Encoding(false), Indent = true });
                    doc.Save(xw);
                }
            }
            File.Move(tmp, Path.GetFullPath(outputPath), overwrite: true);
        }
        finally
        {
            try { if (File.Exists(tmp)) File.Delete(tmp); } catch { }
        }
    }

    // ==================== 3. TSV Exporter ====================

    internal static void ExportTsv(string outputPath, SpreadsheetSheet sheet)
    {
        ValidateWritePath(outputPath);
        var sb = new StringBuilder();
        var maxRow = sheet.RawInputs.Keys.Count > 0 ? sheet.RawInputs.Keys.Max(k => k.Row) : 1;
        var maxCol = sheet.RawInputs.Keys.Count > 0 ? sheet.RawInputs.Keys.Max(k => k.Col) : 1;

        for (var r = 1; r <= maxRow; r++)
        {
            for (var c = 1; c <= maxCol; c++)
            {
                if (c > 1) sb.Append('\t');
                var val = sheet.GetDisplay(r, c).Replace('\t', ' ').Replace('\r', ' ').Replace('\n', ' ');
                sb.Append(val);
            }
            sb.AppendLine();
        }
        WriteAtomicText(outputPath, sb.ToString(), new UTF8Encoding(false));
    }

    // ==================== 4. VisiCalc DIF (.dif) ====================

    internal static SpreadsheetWorkbook ReadDifAsWorkbook(string fileName, Stream stream)
    {
        var text = ReadBoundedText(stream);
        var lines = text.Replace("\r\n", "\n", StringComparison.Ordinal).Split('\n');
        var sheet = new SpreadsheetSheet("DIF", 25, 10);
        var inData = false;
        var row = 0;
        var col = 1;

        for (var i = 0; i < lines.Length; i++)
        {
            var line = lines[i].Trim();
            if (line.Length == 0) continue;

            if (!inData)
            {
                if (string.Equals(line, "DATA", StringComparison.OrdinalIgnoreCase))
                {
                    inData = true;
                    // Skip 0,0 and "" lines following DATA if present
                    if (i + 1 < lines.Length && lines[i + 1].Trim().StartsWith("0,", StringComparison.Ordinal)) i++;
                    if (i + 1 < lines.Length && lines[i + 1].Trim() == "\"\"") i++;
                }
                continue;
            }

            if (line == "-1,0")
            {
                var next = i + 1 < lines.Length ? lines[i + 1].Trim() : "";
                if (string.Equals(next, "BOT", StringComparison.OrdinalIgnoreCase))
                {
                    row++;
                    col = 1;
                    i++;
                }
                else if (string.Equals(next, "EOD", StringComparison.OrdinalIgnoreCase))
                {
                    break;
                }
            }
            else if (line.StartsWith("0,", StringComparison.Ordinal))
            {
                var numPart = line[2..].Trim();
                if (i + 1 < lines.Length) i++;
                if (row >= 1 && col >= 1 && !string.Equals(numPart, "0", StringComparison.Ordinal) ||
                    (i < lines.Length && lines[i].Trim() == "V" && numPart.Length > 0))
                {
                    sheet.RawInputs[(row, col)] = numPart;
                }
                col++;
            }
            else if (line.StartsWith("1,", StringComparison.Ordinal))
            {
                var valLine = i + 1 < lines.Length ? lines[++i].Trim() : "";
                if (valLine.Length >= 2 && valLine.StartsWith('"') && valLine.EndsWith('"'))
                    valLine = valLine[1..^1].Replace("\"\"", "\"", StringComparison.Ordinal);
                if (row >= 1 && col >= 1 && valLine.Length > 0)
                    sheet.RawInputs[(row, col)] = valLine;
                col++;
            }

            if (row > sheet.RowCount) sheet.RowCount = row + 5;
            if (col > sheet.ColumnCount) sheet.ColumnCount = col + 2;
        }

        return new SpreadsheetWorkbook(fileName, [sheet]);
    }

    internal static void SaveDif(string outputPath, SpreadsheetSheet sheet)
    {
        ValidateWritePath(outputPath);
        var maxRow = sheet.RawInputs.Keys.Count > 0 ? sheet.RawInputs.Keys.Max(k => k.Row) : 1;
        var maxCol = sheet.RawInputs.Keys.Count > 0 ? sheet.RawInputs.Keys.Max(k => k.Col) : 1;

        var sb = new StringBuilder();
        sb.AppendLine("TABLE");
        sb.AppendLine("0,1");
        sb.AppendLine("\"MAKAW\"");
        sb.AppendLine("VECTORS");
        sb.AppendLine($"0,{maxCol}");
        sb.AppendLine("\"\"");
        sb.AppendLine("TUPLES");
        sb.AppendLine($"0,{maxRow}");
        sb.AppendLine("\"\"");
        sb.AppendLine("DATA");
        sb.AppendLine("0,0");
        sb.AppendLine("\"\"");

        for (var r = 1; r <= maxRow; r++)
        {
            sb.AppendLine("-1,0");
            sb.AppendLine("BOT");
            for (var c = 1; c <= maxCol; c++)
            {
                var val = sheet.GetDisplay(r, c);
                if (double.TryParse(val, NumberStyles.Any, CultureInfo.InvariantCulture, out var num) && double.IsFinite(num))
                {
                    sb.AppendLine($"0,{num.ToString(CultureInfo.InvariantCulture)}");
                    sb.AppendLine("V");
                }
                else
                {
                    sb.AppendLine("1,0");
                    sb.AppendLine($"\"{val.Replace("\"", "\"\"", StringComparison.Ordinal)}\"");
                }
            }
        }
        sb.AppendLine("-1,0");
        sb.AppendLine("EOD");
        WriteAtomicText(outputPath, sb.ToString(), new UTF8Encoding(false));
    }

    // ==================== 5. SYLK (.sylk / .slk) ====================

    internal static SpreadsheetWorkbook ReadSylkAsWorkbook(string fileName, Stream stream)
    {
        var text = ReadBoundedText(stream);
        var lines = text.Replace("\r\n", "\n", StringComparison.Ordinal).Split('\n');
        var sheet = new SpreadsheetSheet("SYLK", 25, 10);
        var curRow = 1;
        var curCol = 1;

        foreach (var rawLine in lines)
        {
            var line = rawLine.TrimEnd();
            if (line.Length == 0 || line == "E") continue;
            if (!line.StartsWith("C;", StringComparison.OrdinalIgnoreCase)) continue;

            var parts = line[2..].Split(';');
            string? kVal = null;
            string? eFormula = null;
            foreach (var part in parts)
            {
                if (part.StartsWith("Y", StringComparison.OrdinalIgnoreCase) && int.TryParse(part[1..], out var y))
                    curRow = Math.Clamp(y, 1, 2000);
                else if (part.StartsWith("X", StringComparison.OrdinalIgnoreCase) && int.TryParse(part[1..], out var x))
                    curCol = Math.Clamp(x, 1, 200);
                else if (part.StartsWith("K", StringComparison.OrdinalIgnoreCase))
                    kVal = part[1..];
                else if (part.StartsWith("E", StringComparison.OrdinalIgnoreCase))
                    eFormula = part[1..];
            }

            if (curRow > sheet.RowCount) sheet.RowCount = curRow + 5;
            if (curCol > sheet.ColumnCount) sheet.ColumnCount = curCol + 2;

            if (!string.IsNullOrEmpty(eFormula))
            {
                var norm = eFormula.StartsWith('=') ? eFormula : "=" + eFormula;
                sheet.RawInputs[(curRow, curCol)] = ConvertR1C1FormulaToA1(norm, curRow, curCol);
            }
            else if (kVal is not null)
            {
                var cleaned = kVal;
                if (cleaned.Length >= 2 && cleaned.StartsWith('"') && cleaned.EndsWith('"'))
                    cleaned = cleaned[1..^1].Replace("\"\"", "\"", StringComparison.Ordinal);
                sheet.RawInputs[(curRow, curCol)] = cleaned;
            }
        }

        return new SpreadsheetWorkbook(fileName, [sheet]);
    }

    internal static void SaveSylk(string outputPath, SpreadsheetSheet sheet)
    {
        ValidateWritePath(outputPath);
        var maxRow = sheet.RawInputs.Keys.Count > 0 ? sheet.RawInputs.Keys.Max(k => k.Row) : 1;
        var maxCol = sheet.RawInputs.Keys.Count > 0 ? sheet.RawInputs.Keys.Max(k => k.Col) : 1;

        var sb = new StringBuilder();
        sb.AppendLine("ID;PMakaw");
        sb.AppendLine($"B;Y{maxRow};X{maxCol}");
        foreach (var ((r, c), raw) in sheet.RawInputs.OrderBy(k => k.Key.Row).ThenBy(k => k.Key.Col))
        {
            if (string.IsNullOrEmpty(raw)) continue;
            var disp = sheet.GetDisplay(r, c);
            if (raw.StartsWith('='))
            {
                var r1c1 = ConvertA1FormulaToR1C1(raw[1..]);
                var kPart = double.TryParse(disp, NumberStyles.Any, CultureInfo.InvariantCulture, out var dNum)
                    ? dNum.ToString(CultureInfo.InvariantCulture)
                    : $"\"{disp.Replace("\"", "\"\"", StringComparison.Ordinal)}\"";
                sb.AppendLine($"C;Y{r};X{c};K{kPart};E{r1c1}");
            }
            else if (double.TryParse(raw, NumberStyles.Any, CultureInfo.InvariantCulture, out var num) && double.IsFinite(num))
            {
                sb.AppendLine($"C;Y{r};X{c};K{num.ToString(CultureInfo.InvariantCulture)}");
            }
            else
            {
                sb.AppendLine($"C;Y{r};X{c};K\"{raw.Replace("\"", "\"\"", StringComparison.Ordinal)}\"");
            }
        }
        sb.AppendLine("E");
        WriteAtomicText(outputPath, sb.ToString(), new UTF8Encoding(false));
    }

    private static string ConvertR1C1FormulaToA1(string formula, int baseRow, int baseCol) =>
        Regex.Replace(formula, @"R(\[?-?\d*\]?)C(\[?-?\d*\]?)", m =>
        {
            var r = ParseR1C1Coord(m.Groups[1].Value, baseRow);
            var c = ParseR1C1Coord(m.Groups[2].Value, baseCol);
            return $"{new SheetAddress(r, c)}";
        });

    private static int ParseR1C1Coord(string token, int basePos)
    {
        if (string.IsNullOrEmpty(token)) return basePos;
        if (token.StartsWith('[') && token.EndsWith(']') && int.TryParse(token[1..^1], out var rel))
            return Math.Max(1, basePos + rel);
        return int.TryParse(token, out var abs) ? Math.Max(1, abs) : basePos;
    }

    private static string ConvertA1FormulaToR1C1(string formulaBody) =>
        Regex.Replace(formulaBody, @"\b([A-Z]{1,3})(\d+)\b", m =>
        {
            if (SheetAddress.TryParse(m.Value, out var addr))
                return $"R{addr.Row}C{addr.Column}";
            return m.Value;
        }, RegexOptions.IgnoreCase);

    // ==================== 6. Gnumeric (.gnumeric) ====================

    internal static SpreadsheetWorkbook ReadGnumericAsWorkbook(string fileName, Stream stream)
    {
        if (!stream.CanRead || !stream.CanSeek)
            throw new ReaderException("A readable, seekable stream is required.");
        if (stream.Length > MaxStreamBytes)
            throw new ReaderException("Gnumeric file exceeds 16 MB limit.");

        var pos = stream.Position;
        try
        {
            stream.Position = 0;
            Span<byte> hdr = stackalloc byte[2];
            var read = stream.Read(hdr);
            stream.Position = 0;

            using var gz = (read == 2 && FolioFormatRegistry.LooksLikeGzip(hdr))
                ? new GZipStream(stream, CompressionMode.Decompress, leaveOpen: true)
                : null;
            Stream source = gz is not null ? gz : stream;

            var xrSettings = new XmlReaderSettings
            {
                DtdProcessing = DtdProcessing.Prohibit,
                XmlResolver = null,
                MaxCharactersInDocument = MaxStreamBytes,
            };
            using var xr = XmlReader.Create(source, xrSettings);
            var doc = XDocument.Load(xr, LoadOptions.None);

            var sheets = new List<SpreadsheetSheet>();
            foreach (var sheetEl in doc.Descendants().Where(e => e.Name.LocalName == "Sheet").Take(32))
            {
                var name = sheetEl.Elements().FirstOrDefault(e => e.Name.LocalName == "Name")?.Value.Trim();
                if (string.IsNullOrEmpty(name)) name = $"Sheet{sheets.Count + 1}";

                var sheet = new SpreadsheetSheet(name, 25, 10);
                foreach (var cellEl in sheetEl.Descendants().Where(e => e.Name.LocalName == "Cell"))
                {
                    if (!int.TryParse((string?)cellEl.Attribute("Row"), out var r0) ||
                        !int.TryParse((string?)cellEl.Attribute("Col"), out var c0))
                        continue;

                    var r = r0 + 1;
                    var c = c0 + 1;
                    if (r < 1 || r > 2000 || c < 1 || c > 200) continue;

                    var val = cellEl.Value;
                    if (!string.IsNullOrEmpty(val))
                    {
                        sheet.RawInputs[(r, c)] = val;
                        if (r > sheet.RowCount) sheet.RowCount = r + 5;
                        if (c > sheet.ColumnCount) sheet.ColumnCount = c + 2;
                    }
                }
                sheets.Add(sheet);
            }

            if (sheets.Count == 0)
                sheets.Add(new SpreadsheetSheet("Sheet1", 25, 10));

            return new SpreadsheetWorkbook(fileName, sheets);
        }
        catch (Exception ex) when (ex is InvalidDataException or XmlException)
        {
            throw new ReaderException("Gnumeric workbook is invalid or damaged.");
        }
        finally
        {
            stream.Position = pos;
        }
    }

    internal static void SaveGnumeric(string outputPath, SpreadsheetWorkbook workbook)
    {
        ValidateWritePath(outputPath);
        var sheetsEl = new XElement(Gnm + "Sheets");
        foreach (var sheet in workbook.Sheets)
        {
            var maxRow = sheet.RawInputs.Keys.Count > 0 ? sheet.RawInputs.Keys.Max(k => k.Row) - 1 : 0;
            var maxCol = sheet.RawInputs.Keys.Count > 0 ? sheet.RawInputs.Keys.Max(k => k.Col) - 1 : 0;
            var cellsEl = new XElement(Gnm + "Cells");
            foreach (var ((r, c), raw) in sheet.RawInputs.OrderBy(k => k.Key.Row).ThenBy(k => k.Key.Col))
            {
                if (string.IsNullOrEmpty(raw)) continue;
                var valType = raw.StartsWith('=') ? null :
                    (double.TryParse(raw, NumberStyles.Any, CultureInfo.InvariantCulture, out _) ? "40" : "60");
                var cellEl = new XElement(Gnm + "Cell",
                    new XAttribute("Row", r - 1),
                    new XAttribute("Col", c - 1),
                    valType is not null ? new XAttribute("ValueType", valType) : null,
                    raw);
                cellsEl.Add(cellEl);
            }

            sheetsEl.Add(new XElement(Gnm + "Sheet",
                new XElement(Gnm + "Name", sheet.Name),
                new XElement(Gnm + "MaxCol", maxCol),
                new XElement(Gnm + "MaxRow", maxRow),
                cellsEl));
        }

        var doc = new XDocument(
            new XDeclaration("1.0", "utf-8", null),
            new XElement(Gnm + "Workbook",
                new XAttribute(XNamespace.Xmlns + "gnm", Gnm.NamespaceName),
                sheetsEl));

        var dir = Path.GetDirectoryName(Path.GetFullPath(outputPath)) ?? ".";
        Directory.CreateDirectory(dir);
        var tmp = Path.Combine(dir, $".makaw-gnm-{Guid.NewGuid():N}.tmp");
        try
        {
            using (var fs = new FileStream(tmp, FileMode.Create, FileAccess.ReadWrite, FileShare.None))
            using (var gz = new GZipStream(fs, CompressionLevel.Optimal, leaveOpen: false))
            using (var xw = XmlWriter.Create(gz, new XmlWriterSettings { Encoding = new UTF8Encoding(false), Indent = true }))
            {
                doc.Save(xw);
            }
            File.Move(tmp, Path.GetFullPath(outputPath), overwrite: true);
        }
        finally
        {
            try { if (File.Exists(tmp)) File.Delete(tmp); } catch { }
        }
    }

    // ==================== 7. OOXML VBA Macro Guard ====================

    internal static bool HasVbaMacros(string path)
    {
        if (string.IsNullOrWhiteSpace(path) || !File.Exists(path)) return false;
        try
        {
            using var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
            return HasVbaMacros(fs);
        }
        catch { return false; }
    }

    internal static bool HasVbaMacros(Stream stream)
    {
        if (!stream.CanRead || !stream.CanSeek) return false;
        var pos = stream.Position;
        try
        {
            stream.Position = 0;
            Span<byte> hdr = stackalloc byte[4];
            if (stream.Read(hdr) < 4 || !FolioFormatRegistry.LooksLikeZip(hdr)) return false;
            stream.Position = 0;
            using var zip = new ZipArchive(stream, ZipArchiveMode.Read, leaveOpen: true);
            return zip.Entries.Any(e => e.FullName.EndsWith("vbaProject.bin", StringComparison.OrdinalIgnoreCase));
        }
        catch { return false; }
        finally { stream.Position = pos; }
    }

    // ==================== Shared Helpers ====================

    private static string ReadBoundedText(Stream stream)
    {
        if (!stream.CanRead || !stream.CanSeek)
            throw new ReaderException("A readable, seekable stream is required.");
        if (stream.Length > MaxStreamBytes)
            throw new ReaderException("File exceeds 16 MB limit.");
        stream.Position = 0;
        using var reader = new StreamReader(stream, new UTF8Encoding(false, true), detectEncodingFromByteOrderMarks: true, leaveOpen: true);
        return reader.ReadToEnd();
    }

    private static void ValidateWritePath(string outputPath)
    {
        if (string.IsNullOrWhiteSpace(outputPath))
            throw new ReaderException("Specify an output file path.");
        if (FileExclusionFilter.ShouldExclude(outputPath))
            throw new ReaderException("Target filename is excluded by Makaw privacy rules.");
    }

    private static void WriteAtomicText(string outputPath, string text, Encoding encoding)
    {
        var dir = Path.GetDirectoryName(Path.GetFullPath(outputPath)) ?? ".";
        Directory.CreateDirectory(dir);
        var tmp = Path.Combine(dir, $".makaw-doc-{Guid.NewGuid():N}.tmp");
        try
        {
            File.WriteAllText(tmp, text, encoding);
            File.Move(tmp, Path.GetFullPath(outputPath), overwrite: true);
        }
        finally
        {
            try { if (File.Exists(tmp)) File.Delete(tmp); } catch { }
        }
    }
}
