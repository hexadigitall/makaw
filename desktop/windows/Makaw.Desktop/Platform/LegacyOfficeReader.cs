using System.Net;
using System.Text;
using System.Text.RegularExpressions;
using System.Xml.Linq;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

/// <summary>
/// Bounded read-only extractor for legacy Office and rich-text formats (.doc, .rtf, .xls, .ppt)
/// so users can inspect and convert legacy files into modern Makaw Studios safely.
/// </summary>
internal static class LegacyOfficeReader
{
    private const int MaxLegacyFileBytes = 16 * 1024 * 1024;
    private static readonly Encoding Win1252;

    static LegacyOfficeReader()
    {
        Encoding.RegisterProvider(CodePagesEncodingProvider.Instance);
        Win1252 = Encoding.GetEncoding(1252);
    }

    private static readonly HashSet<string> BoilerplateTerms = new(StringComparer.OrdinalIgnoreCase)
    {
        "Root Entry", "WordDocument", "SummaryInformation", "DocumentSummaryInformation",
        "Microsoft Word", "Microsoft Office", "Normal", "Normal.dotm", "Default Paragraph Font",
        "Table Normal", "No List", "Table Grid", "List Paragraph", "Hyperlink", "Balloon Text",
        "Title Char", "Heading 1 Char", "Heading 2 Char", "Subtitle Char", "Header Char", "Footer Char",
        "Click to edit Master title style", "Click to edit Master text styles",
        "Click to edit Master subtitle style", "Second level", "Third level", "Fourth level", "Fifth level",
        "Times New Roman", "Calibri", "Cambria", "Arial", "Symbol", "Wingdings", "MSWordDoc",
    };

    internal static string ReadLegacyDocOrRtfAsMarkup(string fileName, Stream source)
    {
        if (FileExclusionFilter.ShouldExclude(fileName))
            throw new ReaderException("This file is excluded by Makaw’s privacy rules.");

        var bytes = ReadBoundedBytes(source);
        if (bytes.Length == 0) return "# Empty Document";

        var textPreview = Encoding.UTF8.GetString(bytes, 0, Math.Min(bytes.Length, 4096));
        if (textPreview.TrimStart().StartsWith(@"{\rtf", StringComparison.OrdinalIgnoreCase))
        {
            var rtfText = StripRtf(Win1252.GetString(bytes));
            return string.IsNullOrWhiteSpace(rtfText) ? "# Empty RTF Document" : rtfText;
        }

        if (textPreview.Contains("<html", StringComparison.OrdinalIgnoreCase) ||
            textPreview.Contains("<body", StringComparison.OrdinalIgnoreCase))
        {
            var html = Encoding.UTF8.GetString(bytes);
            var noScripts = Regex.Replace(html, @"<(script|style)[^>]*>[\s\S]*?</\1>", " ", RegexOptions.IgnoreCase);
            var clean = WebUtility.HtmlDecode(Regex.Replace(noScripts, @"<(br|p|div|h[1-6]|li|tr)[^>]*>", "\n", RegexOptions.IgnoreCase));
            clean = Regex.Replace(clean, "<[^>]+>", "");
            return NormalizeLegacyLines(clean);
        }

        // Legacy binary .doc (OLE Compound File): extract both Windows-1252 compressed text and UTF-16LE runs.
        var extracted = ExtractDocText(bytes);
        if (string.IsNullOrWhiteSpace(extracted))
            throw new ReaderException("This legacy .doc file appears encrypted or contains no extractable text.");
        return $"# {Path.GetFileNameWithoutExtension(fileName)}\n\n*Imported from legacy binary .doc format (save as .docx to edit with full fidelity).*\n\n{extracted}";
    }

    internal static XlsxWorkbook ReadLegacyXlsAsWorkbook(string fileName, Stream source)
    {
        if (FileExclusionFilter.ShouldExclude(fileName))
            throw new ReaderException("This file is excluded by Makaw’s privacy rules.");

        var bytes = ReadBoundedBytes(source);
        var head = Encoding.UTF8.GetString(bytes, 0, Math.Min(bytes.Length, 4096));

        // Handle Excel 2003 XML SpreadsheetML (.xls saved as XML)
        if (head.Contains("<Workbook", StringComparison.OrdinalIgnoreCase) && head.Contains("<Worksheet", StringComparison.OrdinalIgnoreCase))
        {
            try
            {
                using var ms = new MemoryStream(bytes);
                var doc = XDocument.Load(ms);
                var sheets = new List<XlsxSheet>();
                foreach (var ws in doc.Descendants().Where(e => e.Name.LocalName == "Worksheet"))
                {
                    var name = ws.Attribute(XName.Get("Name", "urn:schemas-microsoft-com:office:spreadsheet"))?.Value
                        ?? ws.Attributes().FirstOrDefault(a => a.Name.LocalName == "Name")?.Value
                        ?? $"Sheet {sheets.Count + 1}";
                    var cells = new Dictionary<(int Row, int Col), string>();
                    var rIdx = 0;
                    var maxCol = 1;
                    foreach (var rowEl in ws.Descendants().Where(e => e.Name.LocalName == "Row"))
                    {
                        rIdx++;
                        var cIdx = 0;
                        foreach (var cellEl in rowEl.Elements().Where(e => e.Name.LocalName == "Cell"))
                        {
                            cIdx++;
                            var val = cellEl.Elements().FirstOrDefault(e => e.Name.LocalName == "Data")?.Value ?? "";
                            if (val.Length > 0)
                            {
                                cells[(rIdx, cIdx)] = val;
                                if (cIdx > maxCol) maxCol = cIdx;
                            }
                        }
                    }
                    sheets.Add(new XlsxSheet(name, Math.Max(1, rIdx), maxCol, cells));
                }
                if (sheets.Count > 0) return new XlsxWorkbook(fileName, sheets);
            }
            catch { }
        }

        // Legacy BIFF .xls fallback: surface readable string/label cells into Sheet 1
        var lines = ExtractUtf16Runs(bytes, minRunLength: 3)
            .Concat(ExtractCp1252Runs(bytes, minRunLength: 4))
            .Where(IsGenuineProseLine)
            .Distinct(StringComparer.Ordinal)
            .Take(250)
            .ToArray();
        var fallbackCells = new Dictionary<(int Row, int Col), string>
        {
            [(1, 1)] = "Imported Legacy .xls Values",
        };
        for (var i = 0; i < lines.Length; i++)
        {
            fallbackCells[(i + 2, 1)] = lines[i];
        }
        return new XlsxWorkbook(fileName, [new XlsxSheet("Legacy Import", fallbackCells.Count, 1, fallbackCells)]);
    }

    internal static List<PresentationSlide> ReadLegacyPptSlides(string fileName, Stream source)
    {
        if (FileExclusionFilter.ShouldExclude(fileName))
            throw new ReaderException("This file is excluded by Makaw’s privacy rules.");

        var bytes = ReadBoundedBytes(source);
        // Parse MS-PPT binary TextCharsAtom (0x0FA0 = UTF-16LE) and TextBytesAtom (0x0FA8 = Windows-1252)
        // in stream order instead of naive byte slicing (which produced mojibake on header records).
        var textAtoms = new List<(int Offset, string Text)>();
        for (var i = 0; i + 8 <= bytes.Length; i++)
        {
            var verInst = (ushort)(bytes[i] | (bytes[i + 1] << 8));
            var recVer = verInst & 0x0F;
            if (recVer != 0) continue;

            var recType = (ushort)(bytes[i + 2] | (bytes[i + 3] << 8));
            if (recType is not (0x0FA0 or 0x0FA8)) continue;

            var recLen = (uint)(bytes[i + 4] | (bytes[i + 5] << 8) | (bytes[i + 6] << 16) | (bytes[i + 7] << 24));
            if (recLen < 2 || recLen > 128 * 1024 || i + 8 + recLen > bytes.Length) continue;

            var raw = recType == 0x0FA0
                ? Encoding.Unicode.GetString(bytes, i + 8, (int)recLen)
                : Win1252.GetString(bytes, i + 8, (int)recLen);

            var clean = NormalizeLegacyLines(raw.Replace('\r', '\n').Replace('\u000B', '\n'));
            if (clean.Length >= 2 && IsGenuineSlideAtom(clean))
            {
                textAtoms.Add((i, clean));
            }
            i += 7 + (int)recLen;
        }

        if (textAtoms.Count == 0)
        {
            var fallback = ExtractCp1252Runs(bytes, minRunLength: 6).Where(IsGenuineProseLine).Distinct().Take(120).ToList();
            if (fallback.Count == 0)
                throw new ReaderException("No readable text found in this legacy .ppt presentation.");
            return fallback.Chunk(6).Select((c, idx) => new PresentationSlide($"Slide {idx + 1}", string.Join("\n", c))).ToList();
        }

        // Deduplicate identical repeated master strings and chunk adjacent title/body atoms cleanly into slides
        var uniqueAtoms = new List<string>();
        foreach (var (_, t) in textAtoms)
        {
            if (uniqueAtoms.Count == 0 || !string.Equals(uniqueAtoms[^1], t, StringComparison.Ordinal))
                uniqueAtoms.Add(t);
        }

        var slides = new List<PresentationSlide>();
        var idxAtom = 0;
        while (idxAtom < uniqueAtoms.Count && slides.Count < 150)
        {
            var chunk = new List<string>();
            var start = idxAtom;
            while (idxAtom < uniqueAtoms.Count && chunk.Count < 4)
            {
                var item = uniqueAtoms[idxAtom];
                // Start a new slide when a short clean heading arrives after substantial body text
                if (chunk.Count >= 2 && item.Length <= 72 && !item.Contains('\n') && chunk[^1].Length > 80)
                    break;
                chunk.Add(item);
                idxAtom++;
            }

            if (chunk.Count == 0) { idxAtom = start + 1; continue; }
            var title = chunk[0].Split('\n')[0].Trim();
            if (title.Length > 90) title = $"Slide {slides.Count + 1}";
            var body = chunk.Count > 1
                ? string.Join("\n\n", chunk.Skip(1))
                : (chunk[0].Contains('\n') ? string.Join("\n", chunk[0].Split('\n').Skip(1)) : "");
            slides.Add(new PresentationSlide(title, body));
        }

        // Extract embedded JPEG/PNG diagrams from legacy MS-PPT Pictures stream (bounded)
        var embeddedImages = ExtractEmbeddedPptImages(bytes);
        if (embeddedImages.Count > 0)
        {
            if (slides.Count == 0)
            {
                for (var imgIdx = 0; imgIdx < embeddedImages.Count; imgIdx++)
                {
                    var (imgBytes, ext) = embeddedImages[imgIdx];
                    var sl = new PresentationSlide($"Slide {imgIdx + 1}", "[Embedded diagram]");
                    sl.VisualElements.Add(new SlideImageElement(0.08, 0.18, 0.84, 0.74, imgBytes, $"diagram_{imgIdx + 1}.{ext}", "Embedded slide diagram"));
                    slides.Add(sl);
                }
            }
            else
            {
                // Spread diagrams cleanly onto content slides (skip title slide 0 when deck has >1 slides)
                var startSlide = slides.Count > 1 ? 1 : 0;
                for (var imgIdx = 0; imgIdx < embeddedImages.Count; imgIdx++)
                {
                    var targetIdx = startSlide + (imgIdx % (slides.Count - startSlide));
                    var sl = slides[targetIdx];
                    var existingImgCount = sl.ImageCount;
                    if (existingImgCount >= 2)
                    {
                        var extra = new PresentationSlide($"Diagram {imgIdx + 1}", $"Visual diagram from {fileName}");
                        extra.VisualElements.Add(new SlideTextElement(0.06, 0.06, 0.88, 0.12, null, null,
                            [new SlideParagraph([new SlideTextRun(extra.Title, 24, true, false, null)])], "title"));
                        var (imgB, extB) = embeddedImages[imgIdx];
                        extra.VisualElements.Add(new SlideImageElement(0.08, 0.20, 0.84, 0.72, imgB, $"diagram_{imgIdx + 1}.{extB}", "Embedded diagram"));
                        slides.Add(extra);
                        continue;
                    }

                    if (!sl.HasRichVisuals)
                    {
                        sl.VisualElements.Add(new SlideTextElement(0.06, 0.06, 0.88, 0.14, null, null,
                            [new SlideParagraph([new SlideTextRun(sl.Title, 24, true, false, null)])], "title"));
                        if (!string.IsNullOrWhiteSpace(sl.Body))
                        {
                            var paras = sl.Body.Split('\n', StringSplitOptions.RemoveEmptyEntries)
                                .Select(line => new SlideParagraph([new SlideTextRun(line.Trim(), 14, false, false, null)]))
                                .ToList();
                            sl.VisualElements.Add(new SlideTextElement(0.06, 0.22, 0.44, 0.68, null, null, paras, "body"));
                        }
                    }

                    var (imgBytes, ext) = embeddedImages[imgIdx];
                    var imgY = existingImgCount == 0 ? 0.22 : 0.56;
                    var imgH = string.IsNullOrWhiteSpace(sl.Body) ? 0.68 : (existingImgCount == 0 ? 0.68 : 0.34);
                    var imgX = string.IsNullOrWhiteSpace(sl.Body) ? 0.12 : 0.52;
                    var imgW = string.IsNullOrWhiteSpace(sl.Body) ? 0.76 : 0.42;
                    sl.VisualElements.Add(new SlideImageElement(imgX, imgY, imgW, imgH, imgBytes, $"diagram_{imgIdx + 1}.{ext}", "Embedded diagram"));
                }
            }
        }

        return slides;
    }

    private static List<(byte[] Bytes, string Ext)> ExtractEmbeddedPptImages(byte[] bytes)
    {
        var images = new List<(byte[] Bytes, string Ext)>();
        const int maxImages = 48;
        const int maxSingleImage = 4 * 1024 * 1024;

        for (var i = 0; i + 16 < bytes.Length && images.Count < maxImages; i++)
        {
            // PNG signature: 89 50 4E 47 0D 0A 1A 0A ... 49 45 4E 44 AE 42 60 82
            if (bytes[i] == 0x89 && bytes[i + 1] == 0x50 && bytes[i + 2] == 0x4E && bytes[i + 3] == 0x47 &&
                bytes[i + 4] == 0x0D && bytes[i + 5] == 0x0A && bytes[i + 6] == 0x1A && bytes[i + 7] == 0x0A)
            {
                var limit = Math.Min(bytes.Length - 8, i + maxSingleImage);
                for (var j = i + 24; j <= limit; j++)
                {
                    if (bytes[j] == 0x49 && bytes[j + 1] == 0x45 && bytes[j + 2] == 0x4E && bytes[j + 3] == 0x44 &&
                        bytes[j + 4] == 0xAE && bytes[j + 5] == 0x42 && bytes[j + 6] == 0x60 && bytes[j + 7] == 0x82)
                    {
                        var len = (j + 8) - i;
                        if (len >= 1024)
                        {
                            var slice = new byte[len];
                            Buffer.BlockCopy(bytes, i, slice, 0, len);
                            images.Add((slice, "png"));
                        }
                        i = j + 7;
                        break;
                    }
                }
                continue;
            }

            // JPEG SOI: FF D8 FF (E0/E1/DB/C0/EE) ... EOI: FF D9
            if (bytes[i] == 0xFF && bytes[i + 1] == 0xD8 && bytes[i + 2] == 0xFF &&
                bytes[i + 3] is 0xE0 or 0xE1 or 0xDB or 0xC0 or 0xEE)
            {
                var limit = Math.Min(bytes.Length - 2, i + maxSingleImage);
                for (var j = i + 128; j <= limit; j++)
                {
                    if (bytes[j] == 0xFF && bytes[j + 1] == 0xD9)
                    {
                        var len = (j + 2) - i;
                        if (len >= 1536)
                        {
                            var slice = new byte[len];
                            Buffer.BlockCopy(bytes, i, slice, 0, len);
                            images.Add((slice, "jpg"));
                            i = j + 1;
                            break;
                        }
                    }
                }
            }
        }
        return images;
    }

    private static byte[] ReadBoundedBytes(Stream source)
    {
        if (source.CanSeek && source.Length > MaxLegacyFileBytes)
            throw new ReaderException("Legacy file exceeds the 16 MB safety limit.");

        using var ms = new MemoryStream();
        var buf = new byte[16 * 1024];
        while (true)
        {
            var read = source.Read(buf, 0, buf.Length);
            if (read == 0) break;
            if (ms.Length + read > MaxLegacyFileBytes)
                throw new ReaderException("Legacy file exceeds the 16 MB safety limit.");
            ms.Write(buf, 0, read);
        }
        return ms.ToArray();
    }

    private static string StripRtf(string rtf)
    {
        var sb = new StringBuilder();
        var depth = 0;
        var skipDepth = -1;
        var i = 0;
        var len = rtf.Length;

        while (i < len)
        {
            var ch = rtf[i];

            if (ch == '\\')
            {
                i++;
                if (i >= len) break;
                var next = rtf[i];

                // Always consume escaped braces/backslashes BEFORE brace-depth tracking!
                if (next is '\\' or '{' or '}')
                {
                    if (skipDepth < 0) sb.Append(next);
                    i++;
                    continue;
                }

                if (next == '\'')
                {
                    if (i + 2 < len && int.TryParse(rtf.Substring(i + 1, 2), System.Globalization.NumberStyles.HexNumber, null, out var code))
                    {
                        if (skipDepth < 0) sb.Append(Win1252.GetString([(byte)code]));
                        i += 3;
                    }
                    else
                    {
                        i++;
                    }
                    continue;
                }

                if (next is '\r' or '\n')
                {
                    if (skipDepth < 0) sb.Append('\n');
                    i++;
                    continue;
                }

                var start = i;
                while (i < len && char.IsLetter(rtf[i])) i++;
                var word = rtf[start..i];
                var paramStart = i;
                if (i < len && rtf[i] == '-') i++;
                while (i < len && char.IsDigit(rtf[i])) i++;
                var paramStr = i > paramStart ? rtf[paramStart..i] : "";
                if (i < len && rtf[i] == ' ') i++;

                if (word == "bin" && int.TryParse(paramStr, out var binLen) && binLen > 0)
                {
                    i = Math.Min(len, i + binLen);
                    continue;
                }

                if (skipDepth < 0)
                {
                    if (word is "par" or "line") sb.Append('\n');
                    else if (word == "tab") sb.Append('\t');
                    else if (word is "emdash") sb.Append('—');
                    else if (word is "endash") sb.Append('–');
                    else if (word is "lquote") sb.Append('‘');
                    else if (word is "rquote") sb.Append('’');
                    else if (word is "ldblquote") sb.Append('“');
                    else if (word is "rdblquote") sb.Append('”');
                    else if (word is "bullet") sb.Append("• ");
                    else if (word == "u" && int.TryParse(paramStr, out var uniCode))
                    {
                        var codePoint = uniCode < 0 ? uniCode + 65536 : uniCode;
                        if (codePoint is >= 32 and <= 0xFFFF) sb.Append((char)codePoint);
                        if (i < len && rtf[i] == '?') i++; // skip ANSI substitution placeholder
                    }
                }
                continue;
            }

            if (ch == '{')
            {
                depth++;
                if (skipDepth < 0)
                {
                    var look = i + 1;
                    while (look < len && rtf[look] is ' ' or '\r' or '\n' or '\t') look++;
                    if (look < len && rtf[look] == '\\')
                    {
                        var span = rtf.AsSpan(look);
                        if (span.StartsWith(@"\*", StringComparison.Ordinal) ||
                            span.StartsWith(@"\fonttbl", StringComparison.Ordinal) ||
                            span.StartsWith(@"\colortbl", StringComparison.Ordinal) ||
                            span.StartsWith(@"\stylesheet", StringComparison.Ordinal) ||
                            span.StartsWith(@"\info", StringComparison.Ordinal) ||
                            span.StartsWith(@"\pict", StringComparison.Ordinal) ||
                            span.StartsWith(@"\object", StringComparison.Ordinal) ||
                            span.StartsWith(@"\mmathPr", StringComparison.Ordinal) ||
                            span.StartsWith(@"\header", StringComparison.Ordinal) ||
                            span.StartsWith(@"\footer", StringComparison.Ordinal))
                        {
                            skipDepth = depth;
                        }
                    }
                }
                i++;
                continue;
            }

            if (ch == '}')
            {
                if (depth == skipDepth) skipDepth = -1;
                depth = Math.Max(0, depth - 1);
                i++;
                continue;
            }

            if (skipDepth < 0 && ch is not ('\r' or '\n'))
            {
                sb.Append(ch);
            }
            i++;
        }

        return NormalizeLegacyLines(sb.ToString());
    }

    private static string ExtractDocText(byte[] bytes)
    {
        var cpRuns = ExtractCp1252Runs(bytes, minRunLength: 14)
            .Where(IsGenuineProseLine)
            .ToList();
        var u16Runs = ExtractUtf16Runs(bytes, minRunLength: 10)
            .Where(IsGenuineProseLine)
            .ToList();

        // Pick whichever encoding holds richer document prose, deduplicating style metadata.
        var combined = cpRuns.Sum(s => s.Length) >= u16Runs.Sum(s => s.Length)
            ? cpRuns
            : u16Runs;

        var result = combined
            .Distinct(StringComparer.Ordinal)
            .Take(500)
            .ToArray();

        return NormalizeLegacyLines(string.Join("\n\n", result));
    }

    private static IEnumerable<string> ExtractCp1252Runs(byte[] bytes, int minRunLength)
    {
        var text = Win1252.GetString(bytes);
        var current = new StringBuilder();
        foreach (var ch in text)
        {
            if (ch == '\r' || ch == '\n')
            {
                if (current.Length > 0 && current[^1] != '\n') current.Append('\n');
            }
            // Exclude 0xFF (ÿ), 0xFE (þ), and control chars — OLE FAT sectors pad with 0xFF/0xFE.
            else if (ch == '\t' || (ch >= 32 && ch <= 0x00FD && !char.IsControl(ch)))
            {
                current.Append(ch);
            }
            else
            {
                if (current.Length >= minRunLength) yield return current.ToString().Trim();
                current.Clear();
            }
        }
        if (current.Length >= minRunLength) yield return current.ToString().Trim();
    }

    private static IEnumerable<string> ExtractUtf16Runs(byte[] bytes, int minRunLength)
    {
        var current = new StringBuilder();
        for (var i = 0; i + 1 < bytes.Length; i += 2)
        {
            var ch = (char)(bytes[i] | (bytes[i + 1] << 8));
            if (ch == '\r' || ch == '\n')
            {
                if (current.Length > 0 && current[^1] != '\n') current.Append('\n');
            }
            else if (ch >= 32 && ch <= 0x024F && !char.IsControl(ch))
            {
                current.Append(ch);
            }
            else
            {
                if (current.Length >= minRunLength) yield return current.ToString().Trim();
                current.Clear();
            }
        }
        if (current.Length >= minRunLength) yield return current.ToString().Trim();
    }

    private static bool IsGenuineProseLine(string line)
    {
        if (string.IsNullOrWhiteSpace(line) || line.Length < 4) return false;
        var trimmed = line.Trim();
        if (BoilerplateTerms.Contains(trimmed)) return false;
        if (trimmed.Contains("Heading ", StringComparison.OrdinalIgnoreCase) && trimmed.Length <= 18) return false;
        if (trimmed.Contains("Colorful ", StringComparison.OrdinalIgnoreCase) && trimmed.Length <= 32) return false;
        if (trimmed.Contains("Root Entry", StringComparison.OrdinalIgnoreCase) ||
            trimmed.Contains("WordDocument", StringComparison.OrdinalIgnoreCase) ||
            trimmed.Contains("SummaryInformation", StringComparison.OrdinalIgnoreCase)) return false;

        var letters = 0;
        var asciiLetters = 0;
        var spaces = 0;
        var weird = 0;
        var maxRepeat = 1;
        var curRepeat = 1;
        char prev = '\0';

        foreach (var ch in trimmed)
        {
            if (ch == prev && ch is not (' ' or '.' or '-' or '_'))
            {
                curRepeat++;
                if (curRepeat > maxRepeat) maxRepeat = curRepeat;
            }
            else
            {
                curRepeat = 1;
                prev = ch;
            }

            if (char.IsLetter(ch))
            {
                letters++;
                if (ch <= 127) asciiLetters++;
            }
            else if (ch == ' ') spaces++;
            else if (!char.IsDigit(ch) && ch is not ('.' or ',' or ':' or ';' or '!' or '?' or '\'' or '"' or '-' or '–' or '—' or '(' or ')' or '/' or '%' or '\n' or '\t'))
                weird++;
        }

        if (maxRepeat >= 6) return false;
        if (letters < 3) return false;
        if (asciiLetters * 2 < letters && spaces < 2) return false;
        if (weird * 4 > trimmed.Length) return false;
        // Require either spaces/sentence structure or substantial alphanumeric identity
        return spaces > 0 || trimmed.Length >= 10;
    }

    private static bool IsGenuineSlideAtom(string text)
    {
        var t = text.Trim();
        if (t.Length < 2) return false;
        if (BoilerplateTerms.Contains(t)) return false;
        if (t.StartsWith("Click to edit Master", StringComparison.OrdinalIgnoreCase)) return false;
        if (t.Contains("Second level\nThird level", StringComparison.OrdinalIgnoreCase)) return false;
        if (t.Length <= 4 && !t.Any(char.IsLetterOrDigit)) return false;
        return t.Any(char.IsLetterOrDigit);
    }

    private static string NormalizeLegacyLines(string raw) =>
        Regex.Replace(raw.Replace("\r\n", "\n").Replace('\r', '\n'), @"\n{3,}", "\n\n").Trim();
}
