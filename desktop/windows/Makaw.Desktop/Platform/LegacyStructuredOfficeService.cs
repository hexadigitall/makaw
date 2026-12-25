using System.Buffers.Binary;
using System.Globalization;
using System.IO.Compression;
using System.Text;
using System.Xml;
using System.Xml.Linq;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

/// <summary>
/// Pure-.NET Tier-2 readers for structured XML/ZIP and binary record legacy office formats:
/// Docs (.hwpx, .kwd, .sxw, .stw, .uot), Sheets (.ksp, .sxc, .stc, .uos, .xlsb, .wk1, .wks, .wb1, .wb2),
/// and Slides (.sxi, .sti, .uop). Zero external dependencies, XXE-safe and bounded.
/// </summary>
internal static class LegacyStructuredOfficeService
{
    private const long MaxEntryBytes = 16L * 1024 * 1024;
    private const int MaxRows = 2000;
    private const int MaxCols = 256;
    private static readonly Encoding Win1252;

    static LegacyStructuredOfficeService()
    {
        Encoding.RegisterProvider(CodePagesEncodingProvider.Instance);
        Win1252 = Encoding.GetEncoding(1252);
    }

    // ==================== 1. STRUCTURED LEGACY DOCS ====================

    internal static string ReadLegacyStructuredDocAsMarkup(string fileName, Stream stream, string ext)
    {
        if (FileExclusionFilter.ShouldExclude(fileName))
            throw new ReaderException("This file is excluded by Makaw’s privacy rules.");

        var normalized = ext.Trim().TrimStart('.').ToLowerInvariant();
        var title = Path.GetFileNameWithoutExtension(fileName);
        var paragraphs = new List<string>();

        switch (normalized)
        {
            case "hwpx":
            {
                using var zip = new ZipArchive(stream, ZipArchiveMode.Read, leaveOpen: true);
                var sections = zip.Entries
                    .Where(e => e.FullName.Contains("section", StringComparison.OrdinalIgnoreCase) &&
                                e.FullName.EndsWith(".xml", StringComparison.OrdinalIgnoreCase))
                    .OrderBy(e => e.FullName, NaturalSortComparer.Instance)
                    .Take(50);

                foreach (var sec in sections)
                {
                    var doc = ReadZipXmlSafe(sec);
                    foreach (var p in doc.Descendants().Where(e => e.Name.LocalName == "p"))
                    {
                        var text = string.Concat(p.Descendants().Where(d => d.Name.LocalName == "t").Select(d => d.Value)).Trim();
                        if (string.IsNullOrEmpty(text)) text = p.Value.Trim();
                        if (!string.IsNullOrWhiteSpace(text)) paragraphs.Add(text);
                    }
                    if (paragraphs.Count == 0)
                    {
                        foreach (var t in doc.Descendants().Where(e => e.Name.LocalName == "t"))
                        {
                            var val = t.Value.Trim();
                            if (!string.IsNullOrEmpty(val)) paragraphs.Add(val);
                        }
                    }
                }
                break;
            }
            case "kwd":
            {
                using var zip = new ZipArchive(stream, ZipArchiveMode.Read, leaveOpen: true);
                var main = FindZipEntry(zip, "maindoc.xml")
                    ?? throw new ReaderException("KWord maindoc.xml entry is missing.");
                var doc = ReadZipXmlSafe(main);
                foreach (var p in doc.Descendants().Where(e => e.Name.LocalName.Equals("PARAGRAPH", StringComparison.OrdinalIgnoreCase)))
                {
                    var val = p.Elements().FirstOrDefault(e => e.Name.LocalName.Equals("TEXT", StringComparison.OrdinalIgnoreCase))?.Value
                              ?? p.Value;
                    if (!string.IsNullOrWhiteSpace(val)) paragraphs.Add(val.Trim());
                }
                break;
            }
            case "sxw" or "stw":
            {
                using var zip = new ZipArchive(stream, ZipArchiveMode.Read, leaveOpen: true);
                var content = FindZipEntry(zip, "content.xml")
                    ?? throw new ReaderException($"OpenOffice 1.x content.xml missing in .{normalized}.");
                var doc = ReadZipXmlSafe(content);
                foreach (var el in doc.Descendants().Where(e => e.Name.LocalName is "h" or "p"))
                {
                    var text = el.Value.Trim();
                    if (string.IsNullOrEmpty(text)) continue;
                    paragraphs.Add(el.Name.LocalName == "h" ? $"## {text}" : text);
                }
                break;
            }
            case "uot":
            {
                using var sr = new StreamReader(stream, Encoding.UTF8, detectEncodingFromByteOrderMarks: true, leaveOpen: true);
                var doc = LoadXmlSafe(sr.ReadToEnd());
                foreach (var el in doc.Descendants().Where(e => e.Name.LocalName is "段落" or "p" or "文本串" or "t"))
                {
                    if (el.Name.LocalName is "文本串" or "t" && el.Parent?.Name.LocalName is "段落" or "p") continue;
                    var text = el.Value.Trim();
                    if (!string.IsNullOrWhiteSpace(text)) paragraphs.Add(text);
                }
                break;
            }
            default:
                throw new ReaderException($"Unsupported structured legacy document extension '.{normalized}'.");
        }

        if (paragraphs.Count == 0)
            paragraphs.Add($"No readable paragraphs were found in {fileName}.");

        return $"# {title}\n\n" + string.Join("\n\n", paragraphs.Take(1500));
    }

    // ==================== 2. STRUCTURED LEGACY SHEETS ====================

    internal static XlsxWorkbook ReadLegacyStructuredSheetAsWorkbook(string fileName, Stream stream, string ext)
    {
        if (FileExclusionFilter.ShouldExclude(fileName))
            throw new ReaderException("This file is excluded by Makaw’s privacy rules.");

        var normalized = ext.Trim().TrimStart('.').ToLowerInvariant();
        return normalized switch
        {
            "ksp" => ReadKSpreadWorkbook(fileName, stream),
            "sxc" or "stc" => ReadStarCalcXmlWorkbook(fileName, stream),
            "uos" => ReadUosWorkbook(fileName, stream),
            "xlsb" => ReadXlsbWorkbook(fileName, stream),
            "wk1" or "wks" or "wb1" or "wb2" => ReadBiffSpreadsheetRecords(fileName, stream, normalized),
            _ => throw new ReaderException($"Unsupported structured spreadsheet extension '.{normalized}'."),
        };
    }

    private static XlsxWorkbook ReadKSpreadWorkbook(string fileName, Stream stream)
    {
        using var zip = new ZipArchive(stream, ZipArchiveMode.Read, leaveOpen: true);
        var main = FindZipEntry(zip, "maindoc.xml") ?? throw new ReaderException("KSpread maindoc.xml is missing.");
        var doc = ReadZipXmlSafe(main);
        var sheets = new List<XlsxSheet>();
        foreach (var tbl in doc.Descendants().Where(e => e.Name.LocalName == "table"))
        {
            var name = tbl.Attribute("name")?.Value?.Trim() ?? $"Sheet {sheets.Count + 1}";
            var cells = new Dictionary<(int Row, int Col), string>();
            int maxR = 1, maxC = 1;
            foreach (var cell in tbl.Elements().Where(e => e.Name.LocalName == "cell"))
            {
                if (!int.TryParse(cell.Attribute("row")?.Value, out var r) ||
                    !int.TryParse(cell.Attribute("column")?.Value, out var c)) continue;
                if (r < 1 || r > MaxRows || c < 1 || c > MaxCols) continue;
                var val = cell.Elements().FirstOrDefault(e => e.Name.LocalName == "text")?.Value?.Trim() ?? cell.Value.Trim();
                if (val.Length > 0)
                {
                    cells[(r, c)] = val;
                    maxR = Math.Max(maxR, r);
                    maxC = Math.Max(maxC, c);
                }
            }
            sheets.Add(new XlsxSheet(name, maxR, maxC, cells));
        }
        return new XlsxWorkbook(fileName, EnsureNonEmptySheets(sheets));
    }

    private static XlsxWorkbook ReadStarCalcXmlWorkbook(string fileName, Stream stream)
    {
        using var zip = new ZipArchive(stream, ZipArchiveMode.Read, leaveOpen: true);
        var content = FindZipEntry(zip, "content.xml") ?? throw new ReaderException("OpenOffice Calc content.xml is missing.");
        var doc = ReadZipXmlSafe(content);
        var sheets = new List<XlsxSheet>();
        foreach (var tbl in doc.Descendants().Where(e => e.Name.LocalName == "table"))
        {
            var name = tbl.Attributes().FirstOrDefault(a => a.Name.LocalName == "name")?.Value?.Trim() ?? $"Sheet {sheets.Count + 1}";
            var cells = new Dictionary<(int Row, int Col), string>();
            var rIdx = 1;
            var maxCol = 1;
            foreach (var row in tbl.Elements().Where(e => e.Name.LocalName == "table-row"))
            {
                if (rIdx > MaxRows) break;
                var cIdx = 1;
                foreach (var cell in row.Elements().Where(e => e.Name.LocalName == "table-cell"))
                {
                    var repAttr = cell.Attributes().FirstOrDefault(a => a.Name.LocalName == "number-columns-repeated")?.Value;
                    var rep = int.TryParse(repAttr, out var rVal) ? Math.Clamp(rVal, 1, 64) : 1;
                    var text = cell.Attributes().FirstOrDefault(a => a.Name.LocalName == "value")?.Value?.Trim();
                    if (string.IsNullOrEmpty(text)) text = string.Concat(cell.Elements().Select(e => e.Value)).Trim();
                    for (var k = 0; k < rep && cIdx <= MaxCols; k++)
                    {
                        if (!string.IsNullOrEmpty(text))
                        {
                            cells[(rIdx, cIdx)] = text;
                            maxCol = Math.Max(maxCol, cIdx);
                        }
                        cIdx++;
                    }
                }
                rIdx++;
            }
            sheets.Add(new XlsxSheet(name, Math.Max(rIdx - 1, 1), maxCol, cells));
        }
        return new XlsxWorkbook(fileName, EnsureNonEmptySheets(sheets));
    }

    private static XlsxWorkbook ReadUosWorkbook(string fileName, Stream stream)
    {
        using var sr = new StreamReader(stream, Encoding.UTF8, detectEncodingFromByteOrderMarks: true, leaveOpen: true);
        var doc = LoadXmlSafe(sr.ReadToEnd());
        var sheets = new List<XlsxSheet>();
        foreach (var ws in doc.Descendants().Where(e => e.Name.LocalName is "工作表" or "sheet" or "table"))
        {
            var name = ws.Attributes().FirstOrDefault(a => a.Name.LocalName is "名称" or "name")?.Value?.Trim() ?? $"Sheet {sheets.Count + 1}";
            var cells = new Dictionary<(int Row, int Col), string>();
            int rIdx = 1, maxCol = 1;
            foreach (var row in ws.Descendants().Where(e => e.Name.LocalName is "行" or "row"))
            {
                if (rIdx > MaxRows) break;
                var cIdx = 1;
                foreach (var cell in row.Elements().Where(e => e.Name.LocalName is "单元格" or "cell"))
                {
                    if (cIdx > MaxCols) break;
                    var val = cell.Value.Trim();
                    if (!string.IsNullOrEmpty(val))
                    {
                        cells[(rIdx, cIdx)] = val;
                        maxCol = Math.Max(maxCol, cIdx);
                    }
                    cIdx++;
                }
                rIdx++;
            }
            sheets.Add(new XlsxSheet(name, Math.Max(rIdx - 1, 1), maxCol, cells));
        }
        return new XlsxWorkbook(fileName, EnsureNonEmptySheets(sheets));
    }

    private static XlsxWorkbook ReadXlsbWorkbook(string fileName, Stream stream)
    {
        using var zip = new ZipArchive(stream, ZipArchiveMode.Read, leaveOpen: true);
        var sst = new List<string>();
        var sstEntry = FindZipEntry(zip, "xl/sharedStrings.bin");
        if (sstEntry is not null && sstEntry.Length <= MaxEntryBytes)
        {
            var sstBytes = ReadZipEntryBytes(sstEntry);
            var pos = 0;
            while (TryReadBiff12Record(sstBytes, ref pos, out var recId, out var payload))
            {
                if (recId == 0x0013 && payload.Length >= 5) // BrtSSTItem: [1B flags][4B charCount][UTF-16LE]
                {
                    var cch = (int)BinaryPrimitives.ReadUInt32LittleEndian(payload.AsSpan(1, 4));
                    var byteLen = Math.Min(Math.Max(0, cch) * 2, payload.Length - 5);
                    sst.Add(byteLen > 0 ? Encoding.Unicode.GetString(payload, 5, byteLen) : "");
                }
            }
        }

        var sheetEntries = zip.Entries
            .Where(e => e.FullName.StartsWith("xl/worksheets/sheet", StringComparison.OrdinalIgnoreCase) &&
                        e.FullName.EndsWith(".bin", StringComparison.OrdinalIgnoreCase))
            .OrderBy(e => e.FullName, NaturalSortComparer.Instance)
            .Take(24)
            .ToArray();

        if (sheetEntries.Length == 0)
            throw new ReaderException("No readable worksheet binary streams found inside .xlsb workbook.");

        var sheets = new List<XlsxSheet>();
        foreach (var entry in sheetEntries)
        {
            var bytes = ReadZipEntryBytes(entry);
            var cells = new Dictionary<(int Row, int Col), string>();
            int curRow = 0, maxR = 1, maxC = 1;
            var pos = 0;

            while (TryReadBiff12Record(bytes, ref pos, out var recId, out var p))
            {
                if (recId == 0x0000 && p.Length >= 4) // BrtRowHdr
                {
                    curRow = (int)BinaryPrimitives.ReadUInt32LittleEndian(p.AsSpan(0, 4));
                    continue;
                }
                if (curRow < 0 || curRow >= MaxRows || p.Length < 8) continue;

                var col = (int)BinaryPrimitives.ReadUInt32LittleEndian(p.AsSpan(0, 4));
                if (col < 0 || col >= MaxCols) continue;

                string? val = null;
                switch (recId)
                {
                    case 0x0002 when p.Length >= 12: // BrtCellRk
                        val = DecodeRkValue(BinaryPrimitives.ReadUInt32LittleEndian(p.AsSpan(8, 4))).ToString("G", CultureInfo.InvariantCulture);
                        break;
                    case 0x0005 when p.Length >= 16: // BrtCellReal
                    case 0x0009 when p.Length >= 16: // BrtFmlaNum
                        val = BitConverter.Int64BitsToDouble(BinaryPrimitives.ReadInt64LittleEndian(p.AsSpan(8, 8))).ToString("G", CultureInfo.InvariantCulture);
                        break;
                    case 0x0006 when p.Length >= 12: // BrtCellSt
                    case 0x0008 when p.Length >= 12: // BrtFmlaString
                    {
                        var cch = (int)BinaryPrimitives.ReadUInt32LittleEndian(p.AsSpan(8, 4));
                        var byteLen = Math.Min(Math.Max(0, cch) * 2, p.Length - 12);
                        if (byteLen > 0) val = Encoding.Unicode.GetString(p, 12, byteLen);
                        break;
                    }
                    case 0x0007 when p.Length >= 12: // BrtCellIsst
                    {
                        var isst = (int)BinaryPrimitives.ReadUInt32LittleEndian(p.AsSpan(8, 4));
                        if (isst >= 0 && isst < sst.Count) val = sst[isst];
                        break;
                    }
                }

                if (!string.IsNullOrEmpty(val))
                {
                    var r1 = curRow + 1;
                    var c1 = col + 1;
                    cells[(r1, c1)] = val;
                    maxR = Math.Max(maxR, r1);
                    maxC = Math.Max(maxC, c1);
                }
            }

            sheets.Add(new XlsxSheet($"Sheet {sheets.Count + 1}", maxR, maxC, cells));
        }

        return new XlsxWorkbook(fileName, EnsureNonEmptySheets(sheets));
    }

    private static bool TryReadBiff12Record(byte[] buf, ref int pos, out uint recordId, out byte[] payload)
    {
        recordId = 0;
        payload = [];
        if (pos >= buf.Length) return false;

        if (!TryReadBiff12VarInt(buf, ref pos, out recordId)) return false;
        if (!TryReadBiff12Length(buf, ref pos, out var len)) return false;
        if (len < 0 || pos + len > buf.Length) return false;

        payload = new byte[len];
        if (len > 0) Array.Copy(buf, pos, payload, 0, len);
        pos += len;
        return true;
    }

    private static bool TryReadBiff12VarInt(byte[] buf, ref int pos, out uint value)
    {
        value = 0;
        for (var i = 0; i < 4 && pos < buf.Length; i++)
        {
            var b = buf[pos++];
            value |= (uint)(b & 0x7F) << (7 * i);
            if ((b & 0x80) == 0) return true;
        }
        return false;
    }

    private static bool TryReadBiff12Length(byte[] buf, ref int pos, out int value)
    {
        value = 0;
        for (var i = 0; i < 4 && pos < buf.Length; i++)
        {
            var b = buf[pos++];
            value |= (b & 0x7F) << (7 * i);
            if ((b & 0x80) == 0) return true;
        }
        return false;
    }

    private static double DecodeRkValue(uint rk)
    {
        double result;
        if ((rk & 0x02) != 0)
        {
            var intVal = unchecked((int)rk) >> 2;
            result = intVal;
        }
        else
        {
            var raw64 = (ulong)(rk & 0xFFFFFFFCu) << 32;
            result = BitConverter.Int64BitsToDouble(unchecked((long)raw64));
        }
        return (rk & 0x01) != 0 ? result / 100.0 : result;
    }

    private static XlsxWorkbook ReadBiffSpreadsheetRecords(string fileName, Stream stream, string ext)
    {
        var raw = ReadBoundedStream(stream);
        var cells = new Dictionary<(int Row, int Col), string>();
        int maxR = 1, maxC = 1;
        var pos = 0;

        while (pos + 4 <= raw.Length)
        {
            var opcode = BinaryPrimitives.ReadUInt16LittleEndian(raw.AsSpan(pos, 2));
            var len = BinaryPrimitives.ReadUInt16LittleEndian(raw.AsSpan(pos + 2, 2));
            pos += 4;
            if (pos + len > raw.Length) break;

            var p = raw.AsSpan(pos, len);
            pos += len;

            // Lotus 1-2-3 (.wk1/.wks) & Quattro Pro (.wb1/.wb2) classic cell opcodes:
            // 0x000D = INTEGER, 0x000E = NUMBER (8B IEEE), 0x000F = LABEL, 0x0010 = FORMULA (8B cached double)
            if (opcode == 0x000D && p.Length >= 7)
            {
                var col = BinaryPrimitives.ReadUInt16LittleEndian(p.Slice(1, 2));
                var row = BinaryPrimitives.ReadUInt16LittleEndian(p.Slice(3, 2));
                var val = BinaryPrimitives.ReadInt16LittleEndian(p.Slice(5, 2));
                if (row < MaxRows && col < MaxCols)
                {
                    var r1 = row + 1;
                    var c1 = col + 1;
                    cells[(r1, c1)] = val.ToString(CultureInfo.InvariantCulture);
                    maxR = Math.Max(maxR, r1);
                    maxC = Math.Max(maxC, c1);
                }
            }
            else if (opcode is 0x000E or 0x0010 && p.Length >= 13)
            {
                var col = BinaryPrimitives.ReadUInt16LittleEndian(p.Slice(1, 2));
                var row = BinaryPrimitives.ReadUInt16LittleEndian(p.Slice(3, 2));
                var d = BitConverter.Int64BitsToDouble(BinaryPrimitives.ReadInt64LittleEndian(p.Slice(5, 8)));
                if (row < MaxRows && col < MaxCols && !double.IsNaN(d) && !double.IsInfinity(d))
                {
                    var r1 = row + 1;
                    var c1 = col + 1;
                    cells[(r1, c1)] = d.ToString("G", CultureInfo.InvariantCulture);
                    maxR = Math.Max(maxR, r1);
                    maxC = Math.Max(maxC, c1);
                }
            }
            else if (opcode == 0x000F && p.Length >= 6)
            {
                var col = BinaryPrimitives.ReadUInt16LittleEndian(p.Slice(1, 2));
                var row = BinaryPrimitives.ReadUInt16LittleEndian(p.Slice(3, 2));
                var textStart = 5;
                if (textStart < p.Length && p[textStart] is (byte)'\'' or (byte)'"' or (byte)'^' or (byte)'\\')
                    textStart++;
                var nul = p[textStart..].IndexOf((byte)0);
                var slice = nul >= 0 ? p.Slice(textStart, nul) : p[textStart..];
                var text = Win1252.GetString(slice).Trim();
                if (row < MaxRows && col < MaxCols && text.Length > 0)
                {
                    var r1 = row + 1;
                    var c1 = col + 1;
                    cells[(r1, c1)] = text;
                    maxR = Math.Max(maxR, r1);
                    maxC = Math.Max(maxC, c1);
                }
            }
            else if (opcode == 0x0001) // EOF
            {
                break;
            }
        }

        if (cells.Count == 0)
        {
            cells[(1, 1)] = $"Binary {ext.ToUpperInvariant()} ({raw.Length} bytes) — no standard BIFF cell opcodes found";
        }

        return new XlsxWorkbook(fileName, [new XlsxSheet(Path.GetFileNameWithoutExtension(fileName), maxR, maxC, cells)]);
    }

    // ==================== 3. STRUCTURED LEGACY SLIDES ====================

    internal static PresentationDeck ReadLegacyStructuredSlidesAsDeck(string fileName, Stream stream, string ext)
    {
        if (FileExclusionFilter.ShouldExclude(fileName))
            throw new ReaderException("This file is excluded by Makaw’s privacy rules.");

        var normalized = ext.Trim().TrimStart('.').ToLowerInvariant();
        var slides = new List<PresentationSlide>();

        if (normalized is "sxi" or "sti")
        {
            using var zip = new ZipArchive(stream, ZipArchiveMode.Read, leaveOpen: true);
            var content = FindZipEntry(zip, "content.xml") ?? throw new ReaderException($"OpenOffice Impress content.xml missing in .{normalized}.");
            var doc = ReadZipXmlSafe(content);
            foreach (var page in doc.Descendants().Where(e => e.Name.LocalName == "page"))
            {
                var lines = page.Descendants()
                    .Where(e => e.Name.LocalName is "p" or "h")
                    .Select(e => e.Value.Trim())
                    .Where(s => s.Length > 0)
                    .ToList();
                var title = lines.FirstOrDefault() ?? $"Slide {slides.Count + 1}";
                var body = lines.Count > 1 ? string.Join("\n", lines.Skip(1)) : "";
                slides.Add(new PresentationSlide(title, body));
            }
        }
        else if (normalized == "uop")
        {
            using var sr = new StreamReader(stream, Encoding.UTF8, detectEncodingFromByteOrderMarks: true, leaveOpen: true);
            var doc = LoadXmlSafe(sr.ReadToEnd());
            foreach (var page in doc.Descendants().Where(e => e.Name.LocalName is "页面" or "page" or "slide"))
            {
                var lines = page.Descendants()
                    .Where(e => e.Name.LocalName is "文本串" or "p" or "t")
                    .Select(e => e.Value.Trim())
                    .Where(s => s.Length > 0)
                    .Distinct(StringComparer.Ordinal)
                    .ToList();
                if (lines.Count == 0) continue;
                slides.Add(new PresentationSlide(lines[0], lines.Count > 1 ? string.Join("\n", lines.Skip(1)) : ""));
            }
        }
        else
        {
            throw new ReaderException($"Unsupported legacy slide extension '.{normalized}'.");
        }

        if (slides.Count == 0)
            slides.Add(new PresentationSlide(Path.GetFileNameWithoutExtension(fileName), $"Imported empty .{normalized} deck."));

        return new PresentationDeck(fileName, DeckThemeKind.ObsidianExecutive, slides);
    }

    private static IReadOnlyList<XlsxSheet> EnsureNonEmptySheets(List<XlsxSheet> sheets)
    {
        if (sheets.Count == 0)
            sheets.Add(new XlsxSheet("Sheet 1", 1, 1, new Dictionary<(int, int), string>()));
        return sheets;
    }

    private static byte[] ReadBoundedStream(Stream stream)
    {
        using var ms = new MemoryStream();
        var buf = new byte[16 * 1024];
        long total = 0;
        while (true)
        {
            var n = stream.Read(buf, 0, buf.Length);
            if (n == 0) break;
            total += n;
            if (total > MaxEntryBytes) throw new ReaderException("Legacy file exceeds 16 MB limit.");
            ms.Write(buf, 0, n);
        }
        return ms.ToArray();
    }

    private static byte[] ReadZipEntryBytes(ZipArchiveEntry entry)
    {
        if (entry.Length > MaxEntryBytes) throw new ReaderException("Archive entry exceeds 16 MB limit.");
        using var s = entry.Open();
        return ReadBoundedStream(s);
    }

    private static ZipArchiveEntry? FindZipEntry(ZipArchive zip, string path)
    {
        var norm = path.Replace('\\', '/').TrimStart('/');
        return zip.GetEntry(norm)
            ?? zip.Entries.FirstOrDefault(e => e.FullName.Replace('\\', '/').TrimStart('/').Equals(norm, StringComparison.OrdinalIgnoreCase));
    }

    private static XDocument ReadZipXmlSafe(ZipArchiveEntry entry)
    {
        var bytes = ReadZipEntryBytes(entry);
        using var ms = new MemoryStream(bytes);
        using var sr = new StreamReader(ms, Encoding.UTF8, detectEncodingFromByteOrderMarks: true);
        return LoadXmlSafe(sr.ReadToEnd());
    }

    private static XDocument LoadXmlSafe(string xml)
    {
        using var sr = new StringReader(xml);
        using var reader = XmlReader.Create(sr, new XmlReaderSettings
        {
            DtdProcessing = DtdProcessing.Prohibit,
            XmlResolver = null,
            MaxCharactersFromEntities = 1024,
        });
        return XDocument.Load(reader, LoadOptions.None);
    }
}
