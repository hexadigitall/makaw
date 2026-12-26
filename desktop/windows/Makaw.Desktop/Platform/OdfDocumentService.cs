using System.Globalization;
using System.IO.Compression;
using System.Text;
using System.Text.RegularExpressions;
using System.Xml;
using System.Xml.Linq;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

/// <summary>
/// Pure-.NET OpenDocument (ODT/OTT/FODT, ODS/OTS/FODS, ODP/OTP/FODP, ODG) reader and writer
/// with strict XXE protection, bounded repeat expansion, and atomic temp-file saves.
/// </summary>
internal static class OdfDocumentService
{
    private static readonly XNamespace Office = "urn:oasis:names:tc:opendocument:xmlns:office:1.0";
    private static readonly XNamespace Text = "urn:oasis:names:tc:opendocument:xmlns:text:1.0";
    private static readonly XNamespace Table = "urn:oasis:names:tc:opendocument:xmlns:table:1.0";
    private static readonly XNamespace Draw = "urn:oasis:names:tc:opendocument:xmlns:drawing:1.0";
    private static readonly XNamespace Presentation = "urn:oasis:names:tc:opendocument:xmlns:presentation:1.0";
    private static readonly XNamespace Style = "urn:oasis:names:tc:opendocument:xmlns:style:1.0";
    private static readonly XNamespace Fo = "urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0";
    private static readonly XNamespace SvgNs = "urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0";
    private static readonly XNamespace Meta = "urn:oasis:names:tc:opendocument:xmlns:meta:1.0";
    private static readonly XNamespace Manifest = "urn:oasis:names:tc:opendocument:xmlns:manifest:1.0";

    private const int MaxOdfXmlBytes = 32 * 1024 * 1024;
    private const int MaxOdsRows = 2000;
    private const int MaxOdsCols = 200;

    internal const string MimeOdt = "application/vnd.oasis.opendocument.text";
    internal const string MimeOtt = "application/vnd.oasis.opendocument.text-template";
    internal const string MimeOds = "application/vnd.oasis.opendocument.spreadsheet";
    internal const string MimeOts = "application/vnd.oasis.opendocument.spreadsheet-template";
    internal const string MimeOdp = "application/vnd.oasis.opendocument.presentation";
    internal const string MimeOtp = "application/vnd.oasis.opendocument.presentation-template";
    internal const string MimeOdg = "application/vnd.oasis.opendocument.graphics";

    // ==================== 1. ODT / OTT / FODT (Word Processing) ====================

    internal static string ReadOdtAsMarkup(Stream stream, bool isFlatXml)
    {
        var doc = LoadOdfXml(stream, isFlatXml);
        var body = doc.Root?.Element(Office + "body")?.Element(Office + "text")
            ?? throw new ReaderException("Invalid OpenDocument Text structure (missing office:text).");

        var sb = new StringBuilder();
        foreach (var node in body.Elements())
        {
            AppendOdtBlock(sb, node, listDepth: 0);
        }

        var result = sb.ToString().Trim();
        return result.Length > 0 ? result : "# Empty OpenDocument\n\n(No text content found.)";
    }

    private static void AppendOdtBlock(StringBuilder sb, XElement el, int listDepth)
    {
        if (el.Name == Text + "h")
        {
            var lvlAttr = (string?)el.Attribute(Text + "outline-level");
            var level = int.TryParse(lvlAttr, out var parsed) ? Math.Clamp(parsed, 1, 3) : 1;
            var txt = ReadOdtInlineText(el).Trim();
            if (txt.Length > 0)
            {
                sb.Append(new string('#', level)).Append(' ').AppendLine(txt).AppendLine();
            }
        }
        else if (el.Name == Text + "p")
        {
            var txt = ReadOdtInlineText(el).Trim();
            if (txt.Length > 0)
            {
                sb.AppendLine(txt).AppendLine();
            }
        }
        else if (el.Name == Text + "list")
        {
            foreach (var item in el.Elements(Text + "list-item"))
            {
                foreach (var child in item.Elements())
                {
                    if (child.Name == Text + "p" || child.Name == Text + "h")
                    {
                        var line = ReadOdtInlineText(child).Trim();
                        if (line.Length > 0)
                        {
                            sb.Append(new string(' ', listDepth * 2)).Append("- ").AppendLine(line);
                        }
                    }
                    else if (child.Name == Text + "list")
                    {
                        AppendOdtBlock(sb, child, listDepth + 1);
                    }
                }
            }
            if (listDepth == 0) sb.AppendLine();
        }
        else if (el.Name == Table + "table")
        {
            var tableRows = new List<List<string>>();
            foreach (var row in el.Elements(Table + "table-row").Take(250))
            {
                var cells = new List<string>();
                foreach (var cell in row.Elements(Table + "table-cell").Take(24))
                {
                    var text = string.Join(" ", cell.Descendants(Text + "p").Select(ReadOdtInlineText).Where(s => s.Length > 0)).Trim();
                    cells.Add(text.Replace("|", "\\|", StringComparison.Ordinal));
                }
                if (cells.Count > 0) tableRows.Add(cells);
            }
            if (tableRows.Count > 0)
            {
                var cols = tableRows.Max(r => r.Count);
                for (var r = 0; r < tableRows.Count; r++)
                {
                    var row = tableRows[r];
                    while (row.Count < cols) row.Add("");
                    sb.Append("| ").Append(string.Join(" | ", row)).AppendLine(" |");
                    if (r == 0)
                    {
                        sb.Append("| ").Append(string.Join(" | ", Enumerable.Repeat("---", cols))).AppendLine(" |");
                    }
                }
                sb.AppendLine();
            }
        }
        else if (el.Name == Text + "section")
        {
            foreach (var child in el.Elements()) AppendOdtBlock(sb, child, listDepth);
        }
    }

    private static string ReadOdtInlineText(XElement parent)
    {
        var sb = new StringBuilder();
        foreach (var node in parent.Nodes())
        {
            switch (node)
            {
                case XText xt:
                    sb.Append(xt.Value);
                    break;
                case XElement xe when xe.Name == Text + "s":
                {
                    var cnt = int.TryParse((string?)xe.Attribute(Text + "c"), out var c) ? Math.Clamp(c, 1, 32) : 1;
                    sb.Append(' ', cnt);
                    break;
                }
                case XElement xe when xe.Name == Text + "tab":
                    sb.Append("    ");
                    break;
                case XElement xe when xe.Name == Text + "line-break":
                    sb.Append(' ');
                    break;
                case XElement xe:
                    sb.Append(ReadOdtInlineText(xe));
                    break;
            }
        }
        return sb.ToString();
    }

    internal static void SaveOdt(string outputPath, string markup, bool isTemplate = false)
    {
        ValidateWritePath(outputPath);
        var mime = isTemplate ? MimeOtt : MimeOdt;
        var contentDoc = BuildOdtContentDocument(markup, isFlatXml: false);
        WriteOdfPackage(outputPath, mime, contentDoc);
    }

    internal static void SaveFodt(string outputPath, string markup)
    {
        ValidateWritePath(outputPath);
        var doc = BuildOdtContentDocument(markup, isFlatXml: true);
        WriteAtomicXml(outputPath, doc);
    }

    private static XDocument BuildOdtContentDocument(string markup, bool isFlatXml)
    {
        var textBody = new XElement(Office + "text");
        var (_, cleanMarkup) = FolioRichCodec.ExtractLayoutAndBody(markup ?? "");
        var lines = cleanMarkup.Replace("\r\n", "\n", StringComparison.Ordinal).Replace('\r', '\n').Split('\n');
        var i = 0;
        while (i < lines.Length)
        {
            var line = lines[i];
            var trimmed = line.Trim();
            if (trimmed.Length == 0 || (trimmed.StartsWith("<!--", StringComparison.Ordinal) && trimmed.EndsWith("-->", StringComparison.Ordinal))) { i++; continue; }

            if (trimmed.StartsWith("### ", StringComparison.Ordinal))
            {
                textBody.Add(new XElement(Text + "h", new XAttribute(Text + "outline-level", 3), new XAttribute(Text + "style-name", "Heading_20_3"), StripInlineMarkdown(trimmed[4..])));
                i++;
            }
            else if (trimmed.StartsWith("## ", StringComparison.Ordinal))
            {
                textBody.Add(new XElement(Text + "h", new XAttribute(Text + "outline-level", 2), new XAttribute(Text + "style-name", "Heading_20_2"), StripInlineMarkdown(trimmed[3..])));
                i++;
            }
            else if (trimmed.StartsWith("# ", StringComparison.Ordinal))
            {
                textBody.Add(new XElement(Text + "h", new XAttribute(Text + "outline-level", 1), new XAttribute(Text + "style-name", "Heading_20_1"), StripInlineMarkdown(trimmed[2..])));
                i++;
            }
            else if (trimmed.StartsWith("- ", StringComparison.Ordinal) || trimmed.StartsWith("* ", StringComparison.Ordinal))
            {
                var listEl = new XElement(Text + "list");
                while (i < lines.Length)
                {
                    var lt = lines[i].Trim();
                    if (!lt.StartsWith("- ", StringComparison.Ordinal) && !lt.StartsWith("* ", StringComparison.Ordinal)) break;
                    listEl.Add(new XElement(Text + "list-item", new XElement(Text + "p", StripInlineMarkdown(lt[2..]))));
                    i++;
                }
                textBody.Add(listEl);
            }
            else if (trimmed.StartsWith('|') && trimmed.EndsWith('|'))
            {
                var tbl = new XElement(Table + "table");
                while (i < lines.Length)
                {
                    var rt = lines[i].Trim();
                    if (!rt.StartsWith('|') || !rt.EndsWith('|')) break;
                    var rawCells = rt.Trim('|').Split('|').Select(c => c.Trim()).ToArray();
                    if (!rawCells.All(c => c.Length > 0 && c.All(ch => ch == '-' || ch == ':')))
                    {
                        var rowEl = new XElement(Table + "table-row");
                        foreach (var c in rawCells)
                        {
                            rowEl.Add(new XElement(Table + "table-cell", new XAttribute(Office + "value-type", "string"), new XElement(Text + "p", StripInlineMarkdown(c))));
                        }
                        tbl.Add(rowEl);
                    }
                    i++;
                }
                textBody.Add(tbl);
            }
            else
            {
                textBody.Add(new XElement(Text + "p", StripInlineMarkdown(trimmed)));
                i++;
            }
        }

        if (isFlatXml)
        {
            return new XDocument(
                new XDeclaration("1.0", "utf-8", null),
                new XElement(Office + "document",
                    BuildOdfNamespaceAttrs(MimeOdt),
                    new XElement(Office + "meta", new XElement(Meta + "generator", "Makaw Desktop")),
                    new XElement(Office + "body", textBody)));
        }

        return new XDocument(
            new XDeclaration("1.0", "utf-8", null),
            new XElement(Office + "document-content",
                BuildOdfNamespaceAttrs(mimetype: null),
                new XElement(Office + "automatic-styles"),
                new XElement(Office + "body", textBody)));
    }

    // ==================== 2. ODS / OTS / FODS (Spreadsheets) ====================

    internal static SpreadsheetWorkbook ReadOdsAsWorkbook(string fileName, Stream stream, bool isFlatXml)
    {
        var doc = LoadOdfXml(stream, isFlatXml);
        var spread = doc.Root?.Element(Office + "body")?.Element(Office + "spreadsheet")
            ?? throw new ReaderException("Invalid OpenDocument Spreadsheet structure (missing office:spreadsheet).");

        var sheets = new List<SpreadsheetSheet>();
        foreach (var tableEl in spread.Elements(Table + "table").Take(32))
        {
            var sheetName = ((string?)tableEl.Attribute(Table + "name"))?.Trim();
            if (string.IsNullOrEmpty(sheetName)) sheetName = $"Sheet{sheets.Count + 1}";

            var cells = new Dictionary<(int Row, int Col), string>();
            var rowIdx = 1;
            var maxRow = 1;
            var maxCol = 1;

            foreach (var rowEl in tableEl.Elements(Table + "table-row"))
            {
                if (rowIdx > MaxOdsRows) break;
                var rowRepeat = ParseRepeatCount((string?)rowEl.Attribute(Table + "number-rows-repeated"), MaxOdsRows - rowIdx + 1);

                var rowCells = new List<(int ColStart, int Repeat, string Value)>();
                var colIdx = 1;
                foreach (var cellEl in rowEl.Elements())
                {
                    if (cellEl.Name != Table + "table-cell" && cellEl.Name != Table + "covered-table-cell") continue;
                    if (colIdx > MaxOdsCols) break;
                    var colRepeat = ParseRepeatCount((string?)cellEl.Attribute(Table + "number-columns-repeated"), MaxOdsCols - colIdx + 1);

                    var val = ExtractOdsCellInput(cellEl);
                    if (!string.IsNullOrEmpty(val))
                    {
                        rowCells.Add((colIdx, colRepeat, val));
                    }
                    colIdx += colRepeat;
                }

                if (rowCells.Count == 0)
                {
                    // Skip massive trailing empty row blocks without expanding
                    if (rowRepeat > 1000) break;
                    rowIdx += rowRepeat;
                    continue;
                }

                var applyRowRepeat = Math.Min(rowRepeat, 64);
                for (var rOff = 0; rOff < applyRowRepeat && rowIdx + rOff <= MaxOdsRows; rOff++)
                {
                    var r = rowIdx + rOff;
                    foreach (var (cStart, cRep, val) in rowCells)
                    {
                        var applyColRepeat = Math.Min(cRep, 32);
                        for (var cOff = 0; cOff < applyColRepeat && cStart + cOff <= MaxOdsCols; cOff++)
                        {
                            var c = cStart + cOff;
                            cells[(r, c)] = val;
                            if (r > maxRow) maxRow = r;
                            if (c > maxCol) maxCol = c;
                        }
                    }
                }
                rowIdx += rowRepeat;
            }

            var sheet = new SpreadsheetSheet(sheetName, Math.Max(maxRow + 5, 25), Math.Max(maxCol + 2, 10));
            foreach (var kv in cells) sheet.RawInputs[kv.Key] = kv.Value;
            sheets.Add(sheet);
        }

        if (sheets.Count == 0)
            sheets.Add(new SpreadsheetSheet("Sheet1", 25, 10));

        return new SpreadsheetWorkbook(fileName, sheets);
    }

    private static string ExtractOdsCellInput(XElement cellEl)
    {
        var rawFormula = (string?)cellEl.Attribute(Table + "formula");
        if (!string.IsNullOrWhiteSpace(rawFormula))
        {
            return NormalizeOpenFormula(rawFormula);
        }

        var valType = (string?)cellEl.Attribute(Office + "value-type");
        if (valType is "float" or "currency" or "percentage")
        {
            var numVal = (string?)cellEl.Attribute(Office + "value");
            if (!string.IsNullOrEmpty(numVal)) return numVal;
        }
        else if (valType == "boolean")
        {
            var bVal = (string?)cellEl.Attribute(Office + "boolean-value");
            if (!string.IsNullOrEmpty(bVal)) return bVal.ToUpperInvariant();
        }
        else if (valType == "date")
        {
            var dVal = (string?)cellEl.Attribute(Office + "date-value");
            if (!string.IsNullOrEmpty(dVal) && cellEl.Elements(Text + "p").FirstOrDefault()?.Value is not { Length: > 0 })
                return dVal;
        }

        var paras = cellEl.Elements(Text + "p").Select(p => p.Value).ToArray();
        return paras.Length > 0 ? string.Join("\n", paras) : "";
    }

    private static string NormalizeOpenFormula(string formula)
    {
        var f = formula.Trim();
        if (f.StartsWith("of:", StringComparison.OrdinalIgnoreCase)) f = f[3..];
        else if (f.StartsWith("oooc:", StringComparison.OrdinalIgnoreCase)) f = f[5..];
        if (!f.StartsWith('=')) f = "=" + f;
        // Convert OpenFormula [.A1:.B4] -> A1:B4 and [.A1] -> A1
        f = Regex.Replace(f, @"\[\.([A-Z]{1,3}\d+):\.([A-Z]{1,3}\d+)\]", "$1:$2", RegexOptions.IgnoreCase);
        f = Regex.Replace(f, @"\[\.([A-Z]{1,3}\d+)\]", "$1", RegexOptions.IgnoreCase);
        f = f.Replace(';', ',');
        return f;
    }

    internal static void SaveOds(string outputPath, SpreadsheetWorkbook workbook, bool isTemplate = false)
    {
        ValidateWritePath(outputPath);
        var mime = isTemplate ? MimeOts : MimeOds;
        var doc = BuildOdsContentDocument(workbook, isFlatXml: false);
        WriteOdfPackage(outputPath, mime, doc);
    }

    internal static void SaveFods(string outputPath, SpreadsheetWorkbook workbook)
    {
        ValidateWritePath(outputPath);
        var doc = BuildOdsContentDocument(workbook, isFlatXml: true);
        WriteAtomicXml(outputPath, doc);
    }

    private static XDocument BuildOdsContentDocument(SpreadsheetWorkbook workbook, bool isFlatXml)
    {
        var spreadEl = new XElement(Office + "spreadsheet");
        foreach (var sheet in workbook.Sheets)
        {
            var tableEl = new XElement(Table + "table", new XAttribute(Table + "name", sheet.Name));
            var maxRow = sheet.RawInputs.Keys.Count > 0 ? sheet.RawInputs.Keys.Max(k => k.Row) : 1;
            var maxCol = sheet.RawInputs.Keys.Count > 0 ? sheet.RawInputs.Keys.Max(k => k.Col) : 1;

            for (var r = 1; r <= maxRow; r++)
            {
                var rowEl = new XElement(Table + "table-row");
                var emptyRun = 0;
                for (var c = 1; c <= maxCol; c++)
                {
                    var raw = sheet.GetRaw(r, c);
                    if (string.IsNullOrEmpty(raw))
                    {
                        emptyRun++;
                        continue;
                    }
                    if (emptyRun > 0)
                    {
                        rowEl.Add(new XElement(Table + "table-cell",
                            emptyRun > 1 ? new XAttribute(Table + "number-columns-repeated", emptyRun) : null));
                        emptyRun = 0;
                    }

                    var disp = sheet.GetDisplay(r, c);
                    var cellEl = new XElement(Table + "table-cell");
                    if (raw.StartsWith('='))
                    {
                        var openFormula = "of:" + Regex.Replace(raw, @"\b([A-Z]{1,3}\d+)\b", "[.$1]");
                        cellEl.Add(new XAttribute(Table + "formula", openFormula));
                        if (double.TryParse(disp, NumberStyles.Any, CultureInfo.InvariantCulture, out var numDisp))
                        {
                            cellEl.Add(new XAttribute(Office + "value-type", "float"));
                            cellEl.Add(new XAttribute(Office + "value", numDisp.ToString(CultureInfo.InvariantCulture)));
                        }
                        else
                        {
                            cellEl.Add(new XAttribute(Office + "value-type", "string"));
                        }
                        cellEl.Add(new XElement(Text + "p", disp));
                    }
                    else if (double.TryParse(raw, NumberStyles.Any, CultureInfo.InvariantCulture, out var numRaw) && double.IsFinite(numRaw))
                    {
                        cellEl.Add(new XAttribute(Office + "value-type", "float"));
                        cellEl.Add(new XAttribute(Office + "value", numRaw.ToString(CultureInfo.InvariantCulture)));
                        cellEl.Add(new XElement(Text + "p", raw));
                    }
                    else
                    {
                        cellEl.Add(new XAttribute(Office + "value-type", "string"));
                        cellEl.Add(new XElement(Text + "p", raw));
                    }
                    rowEl.Add(cellEl);
                }
                tableEl.Add(rowEl);
            }
            spreadEl.Add(tableEl);
        }

        if (isFlatXml)
        {
            return new XDocument(
                new XDeclaration("1.0", "utf-8", null),
                new XElement(Office + "document",
                    BuildOdfNamespaceAttrs(MimeOds),
                    new XElement(Office + "meta", new XElement(Meta + "generator", "Makaw Desktop")),
                    new XElement(Office + "body", spreadEl)));
        }

        return new XDocument(
            new XDeclaration("1.0", "utf-8", null),
            new XElement(Office + "document-content",
                BuildOdfNamespaceAttrs(mimetype: null),
                new XElement(Office + "automatic-styles"),
                new XElement(Office + "body", spreadEl)));
    }

    // ==================== 3. ODP / OTP / FODP (Presentations) ====================

    internal static PresentationDeck ReadOdpAsDeck(string fileName, Stream stream, bool isFlatXml)
    {
        var doc = LoadOdfXml(stream, isFlatXml);
        var pres = doc.Root?.Element(Office + "body")?.Element(Office + "presentation")
            ?? throw new ReaderException("Invalid OpenDocument Presentation structure (missing office:presentation).");

        var slides = new List<PresentationSlide>();
        foreach (var page in pres.Elements(Draw + "page").Take(120))
        {
            var title = "";
            var bodyLines = new List<string>();
            foreach (var frame in page.Elements(Draw + "frame"))
            {
                var pClass = (string?)frame.Attribute(Presentation + "class") ?? "";
                var paras = frame.Descendants(Text + "p").Select(ReadOdtInlineText).Where(s => !string.IsNullOrWhiteSpace(s)).ToList();
                if (paras.Count == 0) continue;

                if (pClass is "title" or "subtitle" && title.Length == 0)
                {
                    title = paras[0].Trim();
                    if (paras.Count > 1) bodyLines.AddRange(paras.Skip(1));
                }
                else if (title.Length == 0)
                {
                    title = paras[0].Trim();
                    if (paras.Count > 1) bodyLines.AddRange(paras.Skip(1));
                }
                else
                {
                    bodyLines.AddRange(paras);
                }
            }

            var notes = "";
            var notesEl = page.Element(Presentation + "notes");
            if (notesEl is not null)
            {
                notes = string.Join("\n", notesEl.Descendants(Text + "p").Select(ReadOdtInlineText).Where(s => !string.IsNullOrWhiteSpace(s)));
            }

            if (title.Length == 0) title = $"Slide {slides.Count + 1}";
            var layout = slides.Count == 0 ? SlideLayoutKind.TitleSlide : SlideLayoutKind.TitleAndBullets;
            slides.Add(new PresentationSlide(title, string.Join("\n", bodyLines), "", notes, layout));
        }

        if (slides.Count == 0)
            slides.Add(new PresentationSlide("Slide 1", ""));

        return new PresentationDeck(fileName, DeckThemeKind.ObsidianExecutive, slides);
    }

    internal static void SaveOdp(string outputPath, PresentationDeck deck, bool isTemplate = false)
    {
        ValidateWritePath(outputPath);
        var mime = isTemplate ? MimeOtp : MimeOdp;
        var doc = BuildOdpContentDocument(deck, isFlatXml: false);
        WriteOdfPackage(outputPath, mime, doc);
    }

    internal static void SaveFodp(string outputPath, PresentationDeck deck)
    {
        ValidateWritePath(outputPath);
        var doc = BuildOdpContentDocument(deck, isFlatXml: true);
        WriteAtomicXml(outputPath, doc);
    }

    private static XDocument BuildOdpContentDocument(PresentationDeck deck, bool isFlatXml)
    {
        var presEl = new XElement(Office + "presentation");
        for (var i = 0; i < deck.Slides.Count; i++)
        {
            var s = deck.Slides[i];
            var pageEl = new XElement(Draw + "page", new XAttribute(Draw + "name", $"page{i + 1}"));

            pageEl.Add(new XElement(Draw + "frame",
                new XAttribute(Presentation + "class", "title"),
                new XAttribute(SvgNs + "x", "1.5cm"),
                new XAttribute(SvgNs + "y", "1.2cm"),
                new XAttribute(SvgNs + "width", "25cm"),
                new XAttribute(SvgNs + "height", "2.6cm"),
                new XElement(Draw + "text-box", new XElement(Text + "p", s.Title ?? $"Slide {i + 1}"))));

            var bodyBox = new XElement(Draw + "text-box");
            var bodyLines = ((s.Body ?? "") + (string.IsNullOrWhiteSpace(s.RightColumn) ? "" : "\n" + s.RightColumn))
                .Replace("\r\n", "\n", StringComparison.Ordinal).Split('\n');
            foreach (var line in bodyLines)
            {
                if (!string.IsNullOrWhiteSpace(line))
                    bodyBox.Add(new XElement(Text + "p", line.TrimEnd()));
            }
            if (!bodyBox.HasElements) bodyBox.Add(new XElement(Text + "p", ""));

            pageEl.Add(new XElement(Draw + "frame",
                new XAttribute(Presentation + "class", "outline"),
                new XAttribute(SvgNs + "x", "1.5cm"),
                new XAttribute(SvgNs + "y", "4.4cm"),
                new XAttribute(SvgNs + "width", "25cm"),
                new XAttribute(SvgNs + "height", "12.5cm"),
                bodyBox));

            if (!string.IsNullOrWhiteSpace(s.Notes))
            {
                var notesBox = new XElement(Draw + "text-box");
                foreach (var nLine in s.Notes.Replace("\r\n", "\n", StringComparison.Ordinal).Split('\n'))
                {
                    if (!string.IsNullOrWhiteSpace(nLine)) notesBox.Add(new XElement(Text + "p", nLine));
                }
                pageEl.Add(new XElement(Presentation + "notes",
                    new XElement(Draw + "frame", new XAttribute(Presentation + "class", "notes"), notesBox)));
            }

            presEl.Add(pageEl);
        }

        if (isFlatXml)
        {
            return new XDocument(
                new XDeclaration("1.0", "utf-8", null),
                new XElement(Office + "document",
                    BuildOdfNamespaceAttrs(MimeOdp),
                    new XElement(Office + "meta", new XElement(Meta + "generator", "Makaw Desktop")),
                    new XElement(Office + "body", presEl)));
        }

        return new XDocument(
            new XDeclaration("1.0", "utf-8", null),
            new XElement(Office + "document-content",
                BuildOdfNamespaceAttrs(mimetype: null),
                new XElement(Office + "automatic-styles"),
                new XElement(Office + "body", presEl)));
    }

    // ==================== 4. ODG (Drawings <-> SVG) ====================

    internal static string ReadOdgAsSvg(Stream stream)
    {
        var doc = LoadOdfXml(stream, isFlatXml: false);
        var drawing = doc.Root?.Element(Office + "body")?.Element(Office + "drawing")
            ?? throw new ReaderException("Invalid OpenDocument Drawing structure (missing office:drawing).");

        var page = drawing.Element(Draw + "page");
        if (page is null)
            return "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 800 600\"></svg>";

        XNamespace svg = "http://www.w3.org/2000/svg";
        var rootSvg = new XElement(svg + "svg", new XAttribute("viewBox", "0 0 800 600"),
            new XElement(svg + "rect", new XAttribute("x", 0), new XAttribute("y", 0), new XAttribute("width", 800), new XAttribute("height", 600), new XAttribute("fill", "#0F172A")));

        foreach (var el in page.Elements())
        {
            var x = ParseSvgLengthPx((string?)el.Attribute(SvgNs + "x"), 40);
            var y = ParseSvgLengthPx((string?)el.Attribute(SvgNs + "y"), 40);
            var w = ParseSvgLengthPx((string?)el.Attribute(SvgNs + "width"), 120);
            var h = ParseSvgLengthPx((string?)el.Attribute(SvgNs + "height"), 80);

            if (el.Name == Draw + "rect")
            {
                rootSvg.Add(new XElement(svg + "rect",
                    new XAttribute("x", Fmt(x)), new XAttribute("y", Fmt(y)),
                    new XAttribute("width", Fmt(w)), new XAttribute("height", Fmt(h)),
                    new XAttribute("fill", "#38BDF8"), new XAttribute("fill-opacity", "0.25"),
                    new XAttribute("stroke", "#38BDF8"), new XAttribute("stroke-width", "2")));
            }
            else if (el.Name == Draw + "ellipse" || el.Name == Draw + "circle")
            {
                rootSvg.Add(new XElement(svg + "ellipse",
                    new XAttribute("cx", Fmt(x + w / 2.0)), new XAttribute("cy", Fmt(y + h / 2.0)),
                    new XAttribute("rx", Fmt(w / 2.0)), new XAttribute("ry", Fmt(h / 2.0)),
                    new XAttribute("fill", "#A855F7"), new XAttribute("fill-opacity", "0.25"),
                    new XAttribute("stroke", "#C084FC"), new XAttribute("stroke-width", "2")));
            }
            else if (el.Name == Draw + "line")
            {
                var x1 = ParseSvgLengthPx((string?)el.Attribute(SvgNs + "x1"), 0);
                var y1 = ParseSvgLengthPx((string?)el.Attribute(SvgNs + "y1"), 0);
                var x2 = ParseSvgLengthPx((string?)el.Attribute(SvgNs + "x2"), 100);
                var y2 = ParseSvgLengthPx((string?)el.Attribute(SvgNs + "y2"), 100);
                rootSvg.Add(new XElement(svg + "line",
                    new XAttribute("x1", Fmt(x1)), new XAttribute("y1", Fmt(y1)),
                    new XAttribute("x2", Fmt(x2)), new XAttribute("y2", Fmt(y2)),
                    new XAttribute("stroke", "#F59E0B"), new XAttribute("stroke-width", "2")));
            }
            else if (el.Name == Draw + "frame")
            {
                var txt = string.Join(" ", el.Descendants(Text + "p").Select(ReadOdtInlineText)).Trim();
                if (txt.Length > 0)
                {
                    rootSvg.Add(new XElement(svg + "text",
                        new XAttribute("x", Fmt(x)), new XAttribute("y", Fmt(y + 18)),
                        new XAttribute("fill", "#F8FAFC"), new XAttribute("font-size", "16"),
                        txt));
                }
            }
        }

        return new XDocument(rootSvg).ToString(SaveOptions.DisableFormatting);
    }

    internal static void SaveOdgFromSvg(string outputPath, string svgXml)
    {
        ValidateWritePath(outputPath);
        var pageEl = new XElement(Draw + "page", new XAttribute(Draw + "name", "page1"));

        var parsed = XDocument.Parse(svgXml, LoadOptions.None);
        if (parsed.Root is { } root)
        {
            foreach (var el in root.Descendants())
            {
                var name = el.Name.LocalName.ToLowerInvariant();
                if (name == "rect")
                {
                    var x = ParseSvgLengthPx((string?)el.Attribute("x"), 0);
                    var y = ParseSvgLengthPx((string?)el.Attribute("y"), 0);
                    var w = ParseSvgLengthPx((string?)el.Attribute("width"), 100);
                    var h = ParseSvgLengthPx((string?)el.Attribute("height"), 60);
                    if (x == 0 && y == 0 && w >= 799 && h >= 599) continue; // skip canvas bg
                    pageEl.Add(new XElement(Draw + "rect",
                        new XAttribute(SvgNs + "x", PxToCm(x)), new XAttribute(SvgNs + "y", PxToCm(y)),
                        new XAttribute(SvgNs + "width", PxToCm(w)), new XAttribute(SvgNs + "height", PxToCm(h))));
                }
                else if (name is "ellipse" or "circle")
                {
                    var cx = ParseSvgLengthPx((string?)el.Attribute("cx"), 60);
                    var cy = ParseSvgLengthPx((string?)el.Attribute("cy"), 60);
                    var rx = name == "circle" ? ParseSvgLengthPx((string?)el.Attribute("r"), 30) : ParseSvgLengthPx((string?)el.Attribute("rx"), 40);
                    var ry = name == "circle" ? rx : ParseSvgLengthPx((string?)el.Attribute("ry"), 30);
                    pageEl.Add(new XElement(Draw + "ellipse",
                        new XAttribute(SvgNs + "x", PxToCm(cx - rx)), new XAttribute(SvgNs + "y", PxToCm(cy - ry)),
                        new XAttribute(SvgNs + "width", PxToCm(rx * 2)), new XAttribute(SvgNs + "height", PxToCm(ry * 2))));
                }
                else if (name == "line")
                {
                    pageEl.Add(new XElement(Draw + "line",
                        new XAttribute(SvgNs + "x1", PxToCm(ParseSvgLengthPx((string?)el.Attribute("x1"), 0))),
                        new XAttribute(SvgNs + "y1", PxToCm(ParseSvgLengthPx((string?)el.Attribute("y1"), 0))),
                        new XAttribute(SvgNs + "x2", PxToCm(ParseSvgLengthPx((string?)el.Attribute("x2"), 100))),
                        new XAttribute(SvgNs + "y2", PxToCm(ParseSvgLengthPx((string?)el.Attribute("y2"), 100)))));
                }
                else if (name == "text" && !string.IsNullOrWhiteSpace(el.Value))
                {
                    pageEl.Add(new XElement(Draw + "frame",
                        new XAttribute(SvgNs + "x", PxToCm(ParseSvgLengthPx((string?)el.Attribute("x"), 20))),
                        new XAttribute(SvgNs + "y", PxToCm(ParseSvgLengthPx((string?)el.Attribute("y"), 20))),
                        new XAttribute(SvgNs + "width", "12cm"), new XAttribute(SvgNs + "height", "2cm"),
                        new XElement(Draw + "text-box", new XElement(Text + "p", el.Value.Trim()))));
                }
            }
        }

        var contentDoc = new XDocument(
            new XDeclaration("1.0", "utf-8", null),
            new XElement(Office + "document-content",
                BuildOdfNamespaceAttrs(mimetype: null),
                new XElement(Office + "automatic-styles"),
                new XElement(Office + "body", new XElement(Office + "drawing", pageEl))));

        WriteOdfPackage(outputPath, MimeOdg, contentDoc);
    }

    // ==================== Shared ODF Helpers ====================

    private static XDocument LoadOdfXml(Stream stream, bool isFlatXml)
    {
        if (!stream.CanRead || !stream.CanSeek)
            throw new ReaderException("A readable, seekable stream is required.");

        var pos = stream.Position;
        try
        {
            stream.Position = 0;
            Span<byte> hdr = stackalloc byte[4];
            var read = stream.Read(hdr);
            stream.Position = 0;

            var settings = new XmlReaderSettings
            {
                DtdProcessing = DtdProcessing.Prohibit,
                XmlResolver = null,
                MaxCharactersInDocument = MaxOdfXmlBytes,
                IgnoreWhitespace = false,
            };

            if (!isFlatXml && read >= 4 && FolioFormatRegistry.LooksLikeZip(hdr))
            {
                using var archive = new ZipArchive(stream, ZipArchiveMode.Read, leaveOpen: true);
                var contentEntry = archive.Entries.FirstOrDefault(e =>
                    e.FullName.Equals("content.xml", StringComparison.OrdinalIgnoreCase));
                if (contentEntry is null)
                    throw new ReaderException("OpenDocument package is missing content.xml.");
                if (contentEntry.Length > MaxOdfXmlBytes)
                    throw new ReaderException("OpenDocument content.xml exceeds 32 MB safety limit.");

                using var entryStream = contentEntry.Open();
                using var xr = XmlReader.Create(entryStream, settings);
                return XDocument.Load(xr, LoadOptions.None);
            }

            if (stream.Length > MaxOdfXmlBytes)
                throw new ReaderException("Flat OpenDocument XML exceeds 32 MB safety limit.");

            using var xmlReader = XmlReader.Create(stream, settings);
            return XDocument.Load(xmlReader, LoadOptions.None);
        }
        catch (Exception ex) when (ex is InvalidDataException or XmlException)
        {
            throw new ReaderException("OpenDocument file is damaged or invalid.");
        }
        finally
        {
            stream.Position = pos;
        }
    }

    private static void WriteOdfPackage(string outputPath, string mimeType, XDocument contentDoc)
    {
        var dir = Path.GetDirectoryName(Path.GetFullPath(outputPath)) ?? ".";
        Directory.CreateDirectory(dir);
        var tmp = Path.Combine(dir, $".makaw-odf-{Guid.NewGuid():N}.tmp");
        try
        {
            using (var fs = new FileStream(tmp, FileMode.Create, FileAccess.ReadWrite, FileShare.None))
            using (var zip = new ZipArchive(fs, ZipArchiveMode.Create, leaveOpen: false))
            {
                // OASIS §3.3 requires uncompressed 'mimetype' as the first ZIP entry
                var mimeEntry = zip.CreateEntry("mimetype", CompressionLevel.NoCompression);
                using (var ms = mimeEntry.Open())
                {
                    var bytes = Encoding.ASCII.GetBytes(mimeType);
                    ms.Write(bytes, 0, bytes.Length);
                }

                WriteXmlEntry(zip, "META-INF/manifest.xml", new XDocument(
                    new XDeclaration("1.0", "utf-8", null),
                    new XElement(Manifest + "manifest",
                        new XAttribute(XNamespace.Xmlns + "manifest", Manifest.NamespaceName),
                        new XAttribute(Manifest + "version", "1.2"),
                        new XElement(Manifest + "file-entry", new XAttribute(Manifest + "full-path", "/"), new XAttribute(Manifest + "media-type", mimeType)),
                        new XElement(Manifest + "file-entry", new XAttribute(Manifest + "full-path", "content.xml"), new XAttribute(Manifest + "media-type", "text/xml")),
                        new XElement(Manifest + "file-entry", new XAttribute(Manifest + "full-path", "styles.xml"), new XAttribute(Manifest + "media-type", "text/xml")),
                        new XElement(Manifest + "file-entry", new XAttribute(Manifest + "full-path", "meta.xml"), new XAttribute(Manifest + "media-type", "text/xml")))));

                WriteXmlEntry(zip, "meta.xml", new XDocument(
                    new XDeclaration("1.0", "utf-8", null),
                    new XElement(Office + "document-meta",
                        new XAttribute(XNamespace.Xmlns + "office", Office.NamespaceName),
                        new XAttribute(XNamespace.Xmlns + "meta", Meta.NamespaceName),
                        new XAttribute(Office + "version", "1.2"),
                        new XElement(Office + "meta", new XElement(Meta + "generator", "Makaw Desktop")))));

                WriteXmlEntry(zip, "styles.xml", new XDocument(
                    new XDeclaration("1.0", "utf-8", null),
                    new XElement(Office + "document-styles",
                        new XAttribute(XNamespace.Xmlns + "office", Office.NamespaceName),
                        new XAttribute(XNamespace.Xmlns + "style", Style.NamespaceName),
                        new XAttribute(XNamespace.Xmlns + "fo", Fo.NamespaceName),
                        new XAttribute(Office + "version", "1.2"),
                        new XElement(Office + "styles"))));

                WriteXmlEntry(zip, "content.xml", contentDoc);
            }

            File.Move(tmp, Path.GetFullPath(outputPath), overwrite: true);
        }
        finally
        {
            try { if (File.Exists(tmp)) File.Delete(tmp); } catch { }
        }
    }

    private static void WriteAtomicXml(string outputPath, XDocument doc)
    {
        var dir = Path.GetDirectoryName(Path.GetFullPath(outputPath)) ?? ".";
        Directory.CreateDirectory(dir);
        var tmp = Path.Combine(dir, $".makaw-fodf-{Guid.NewGuid():N}.tmp");
        try
        {
            using (var fs = new FileStream(tmp, FileMode.Create, FileAccess.ReadWrite, FileShare.None))
            using (var xw = XmlWriter.Create(fs, new XmlWriterSettings { Encoding = new UTF8Encoding(false), Indent = true }))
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

    private static void WriteXmlEntry(ZipArchive zip, string entryName, XDocument doc)
    {
        var entry = zip.CreateEntry(entryName, CompressionLevel.Optimal);
        using var stream = entry.Open();
        using var xw = XmlWriter.Create(stream, new XmlWriterSettings { Encoding = new UTF8Encoding(false), Indent = false });
        doc.Save(xw);
    }

    private static object[] BuildOdfNamespaceAttrs(string? mimetype)
    {
        var list = new List<object>
        {
            new XAttribute(XNamespace.Xmlns + "office", Office.NamespaceName),
            new XAttribute(XNamespace.Xmlns + "text", Text.NamespaceName),
            new XAttribute(XNamespace.Xmlns + "table", Table.NamespaceName),
            new XAttribute(XNamespace.Xmlns + "draw", Draw.NamespaceName),
            new XAttribute(XNamespace.Xmlns + "presentation", Presentation.NamespaceName),
            new XAttribute(XNamespace.Xmlns + "style", Style.NamespaceName),
            new XAttribute(XNamespace.Xmlns + "fo", Fo.NamespaceName),
            new XAttribute(XNamespace.Xmlns + "svg", SvgNs.NamespaceName),
            new XAttribute(XNamespace.Xmlns + "meta", Meta.NamespaceName),
            new XAttribute(Office + "version", "1.2"),
        };
        if (!string.IsNullOrEmpty(mimetype))
            list.Add(new XAttribute(Office + "mimetype", mimetype));
        return list.ToArray();
    }

    private static void ValidateWritePath(string outputPath)
    {
        if (string.IsNullOrWhiteSpace(outputPath))
            throw new ReaderException("Specify an output file path.");
        if (FileExclusionFilter.ShouldExclude(outputPath))
            throw new ReaderException("Target filename is excluded by Makaw privacy rules.");
    }

    private static int ParseRepeatCount(string? raw, int cap) =>
        int.TryParse(raw, out var n) && n > 1 ? Math.Min(n, Math.Max(1, cap)) : 1;

    private static string StripInlineMarkdown(string text) =>
        Regex.Replace(text, @"(\*\*|__|`)([^\*_`]+)\1", "$2");

    private static double ParseSvgLengthPx(string? raw, double fallback)
    {
        if (string.IsNullOrWhiteSpace(raw)) return fallback;
        var s = raw.Trim().ToLowerInvariant();
        var mult = 1.0;
        if (s.EndsWith("cm", StringComparison.Ordinal)) { mult = 37.795; s = s[..^2]; }
        else if (s.EndsWith("mm", StringComparison.Ordinal)) { mult = 3.7795; s = s[..^2]; }
        else if (s.EndsWith("in", StringComparison.Ordinal)) { mult = 96.0; s = s[..^2]; }
        else if (s.EndsWith("pt", StringComparison.Ordinal)) { mult = 96.0 / 72.0; s = s[..^2]; }
        else if (s.EndsWith("px", StringComparison.Ordinal)) { s = s[..^2]; }

        return double.TryParse(s, NumberStyles.Any, CultureInfo.InvariantCulture, out var num) && double.IsFinite(num)
            ? num * mult
            : fallback;
    }

    private static string PxToCm(double px) =>
        (px / 37.795).ToString("0.###", CultureInfo.InvariantCulture) + "cm";

    private static string Fmt(double v) =>
        v.ToString("0.##", CultureInfo.InvariantCulture);
}
