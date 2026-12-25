using System.IO.Compression;
using System.Text;
using System.Xml;
using System.Xml.Linq;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

// Bounded high-fidelity OOXML DOCX reader supporting paragraphs, inline bold/italic,
// lists, merged/ragged tables, and embedded images from word/media/*.
internal static class DocxBodyReader
{
    internal const int MaxMainPartBytes = 16 * 1024 * 1024;
    internal const int MaxDepth = 64;
    internal const int MaxNodes = 320_000;
    internal const int MaxBodyBlocks = 8_192;
    internal const int MaxDocumentChars = 2_000_000;
    internal const int MaxParagraphChars = 16_384;
    internal const int MaxSectionChars = 32_768;
    internal const int MaxSectionBlocks = 64;
    internal const int MaxSectionUnits = 2_000;
    internal const int MaxTableRows = 250;
    internal const int MaxTableColumns = 24;
    internal const int MaxCellChars = 4_096;
    private const int MaxSingleImageBytes = 4 * 1024 * 1024;
    private const int MaxImagesPerDoc = 40;
    private const string Unreadable = "This DOCX is invalid or damaged. Choose a readable DOCX file.";
    private static readonly XNamespace Transitional = "http://schemas.openxmlformats.org/wordprocessingml/2006/main";
    private static readonly XNamespace Strict = "http://purl.oclc.org/ooxml/wordprocessingml/main";
    private static readonly XNamespace M = OmmlMathConverter.M;
    private static readonly XNamespace A = "http://schemas.openxmlformats.org/drawingml/2006/main";
    private static readonly XNamespace Wp = "http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing";
    private static readonly XNamespace R = "http://schemas.openxmlformats.org/officeDocument/2006/relationships";
    private static readonly XNamespace Vml = "urn:schemas-microsoft-com:vml";
    private static readonly XNamespace PkgRel = "http://schemas.openxmlformats.org/package/2006/relationships";

    internal static DocxDocument Read(string name, Stream source, CancellationToken token)
    {
        var probe = OfficePackageProbe.Inspect(name, source, token);
        if (probe is not { Kind: OfficeFileKind.Docx, State: OfficeProbeState.MatchingMetadata, MainPart: { } part })
        {
            throw new ReaderException(probe.State switch
            {
                OfficeProbeState.Excluded => "This file is excluded by Makaw’s privacy rules. Choose another DOCX.",
                OfficeProbeState.LimitExceeded => Limit().Message,
                OfficeProbeState.CompoundContainer => "This DOCX may be password-protected or in another format. Choose an unprotected DOCX copy.",
                OfficeProbeState.FormatMismatch => "The file contents do not match DOCX. Choose a DOCX file rather than renaming another format.",
                _ => Unreadable,
            });
        }

        return ReadPartFromZip(source, part, token);
    }

    internal static DocxDocument ReadVariant(string name, Stream source, CancellationToken token)
    {
        if (FileExclusionFilter.ShouldExclude(name))
            throw new ReaderException("This file is excluded by Makaw’s privacy rules.");
        if (!source.CanRead || !source.CanSeek)
            throw new ReaderException(Unreadable);
        if (source.Length > OfficePackageProbe.MaxArchiveBytes)
            throw Limit();

        var pos = source.Position;
        try
        {
            source.Position = 0;
            Span<byte> hdr = stackalloc byte[8];
            if (source.Read(hdr) < 4) throw new ReaderException(Unreadable);
            if (FolioFormatRegistry.LooksLikeOle2(hdr))
                throw new ReaderException("This Word file appears encrypted or legacy OLE2. Choose an unprotected copy.");
            if (!FolioFormatRegistry.LooksLikeZip(hdr))
                throw new ReaderException(Unreadable);

            source.Position = 0;
            using var archive = new ZipArchive(source, ZipArchiveMode.Read, leaveOpen: true);
            var part = ResolveWordMainPart(archive, token) ?? "word/document.xml";
            if (archive.GetEntry(part) is null) throw new ReaderException(Unreadable);
            return ReadPartFromZip(source, part, token);
        }
        catch (ReaderException) { throw; }
        catch (Exception ex) when (ex is InvalidDataException or EndOfStreamException or XmlException or NotSupportedException)
        {
            throw new ReaderException(Unreadable);
        }
        finally { source.Position = pos; }
    }

    private static string? ResolveWordMainPart(ZipArchive archive, CancellationToken token)
    {
        var relEntry = archive.GetEntry("_rels/.rels");
        if (relEntry is null || relEntry.Length > OfficePackageProbe.MaxMetadataBytes) return null;
        var root = ReadRoot(relEntry, token);
        foreach (var el in root.Elements())
        {
            if (el.Name.LocalName != "Relationship") continue;
            var type = (string?)el.Attribute("Type") ?? "";
            if (type.EndsWith("/officeDocument", StringComparison.OrdinalIgnoreCase))
            {
                var target = ((string?)el.Attribute("Target") ?? "").TrimStart('/');
                if (target.Length > 0) return target;
            }
        }
        return null;
    }

    private static DocxDocument ReadPartFromZip(Stream source, string part, CancellationToken token)
    {
        var position = source.Position;
        try
        {
            source.Position = 0;
            using var archive = new ZipArchive(source, ZipArchiveMode.Read, leaveOpen: true);
            var entry = archive.Entries.FirstOrDefault(item => item.FullName.Equals(part, StringComparison.OrdinalIgnoreCase));
            if (entry is null) throw new ReaderException(Unreadable);
            var root = ReadRoot(entry, token);
            var w = root.Name.Namespace;
            if ((w != Transitional && w != Strict) || root.Name != w + "document") throw new ReaderException(Unreadable);
            var bodies = root.Elements(w + "body").Take(2).ToArray();
            if (bodies.Length != 1) throw new ReaderException(Unreadable);

            var rels = ReadDocumentRels(archive, part, token);
            return new Reflow(w, archive, rels, token).ReadBody(bodies[0]);
        }
        catch (Exception ex) when (ex is InvalidDataException or EndOfStreamException or XmlException or NotSupportedException)
        {
            throw new ReaderException(Unreadable);
        }
        finally { source.Position = position; }
    }

    private static Dictionary<string, string> ReadDocumentRels(ZipArchive archive, string mainPartPath, CancellationToken token)
    {
        var map = new Dictionary<string, string>(StringComparer.Ordinal);
        var dir = Path.GetDirectoryName(mainPartPath)?.Replace('\\', '/') ?? "word";
        var relsPath = string.IsNullOrEmpty(dir)
            ? $"_rels/{Path.GetFileName(mainPartPath)}.rels"
            : $"{dir}/_rels/{Path.GetFileName(mainPartPath)}.rels";
        var relEntry = archive.Entries.FirstOrDefault(e => e.FullName.Equals(relsPath, StringComparison.OrdinalIgnoreCase));
        if (relEntry is null) return map;

        try
        {
            var doc = ReadXml(relEntry, token);
            foreach (var rel in doc.Descendants(PkgRel + "Relationship"))
            {
                var id = rel.Attribute("Id")?.Value;
                var target = rel.Attribute("Target")?.Value;
                if (!string.IsNullOrEmpty(id) && !string.IsNullOrEmpty(target))
                {
                    // External targets (hyperlinks) are absolute URLs — never
                    // normalize them into zip paths (would corrupt https://).
                    map[id] = string.Equals(rel.Attribute("TargetMode")?.Value, "External", StringComparison.OrdinalIgnoreCase)
                        ? target
                        : NormalizeZipPath(dir, target);
                }
            }
        }
        catch { }
        return map;
    }

    private static string NormalizeZipPath(string baseDir, string relTarget)
    {
        var clean = relTarget.Replace('\\', '/');
        if (clean.StartsWith('/')) return clean.TrimStart('/');
        var parts = baseDir.Split('/', StringSplitOptions.RemoveEmptyEntries).ToList();
        foreach (var seg in clean.Split('/', StringSplitOptions.RemoveEmptyEntries))
        {
            if (seg == ".") continue;
            if (seg == ".." && parts.Count > 0) parts.RemoveAt(parts.Count - 1);
            else if (seg != "..") parts.Add(seg);
        }
        return string.Join('/', parts);
    }

    private static XDocument ReadXml(ZipArchiveEntry entry, CancellationToken token)
    {
        using var s = entry.Open();
        using var ms = new MemoryStream();
        var buf = new byte[8192];
        var total = 0;
        while (true)
        {
            token.ThrowIfCancellationRequested();
            var read = s.Read(buf, 0, buf.Length);
            if (read == 0) break;
            if ((total += read) > 2 * 1024 * 1024) break;
            ms.Write(buf, 0, read);
        }
        ms.Position = 0;
        var settings = new XmlReaderSettings { DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null };
        using var xr = XmlReader.Create(ms, settings);
        return XDocument.Load(xr, LoadOptions.None);
    }

    private static XElement ReadRoot(ZipArchiveEntry entry, CancellationToken token)
    {
        if (entry.Length > MaxMainPartBytes) throw Limit();
        using var input = entry.Open();
        using var payload = new MemoryStream();
        Span<byte> buffer = stackalloc byte[8192];
        while (true)
        {
            token.ThrowIfCancellationRequested();
            var count = input.Read(buffer[..Math.Min(buffer.Length, MaxMainPartBytes + 1 - (int)payload.Length)]);
            if (count == 0) break;
            if (payload.Length + count > MaxMainPartBytes) throw Limit();
            payload.Write(buffer[..count]);
        }

        var settings = new XmlReaderSettings
        {
            DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null, MaxCharactersInDocument = MaxMainPartBytes,
            IgnoreComments = true, IgnoreProcessingInstructions = true,
        };
        payload.Position = 0;
        using (var scan = XmlReader.Create(payload, settings))
        {
            var nodes = 0;
            while (scan.Read())
            {
                token.ThrowIfCancellationRequested();
                nodes += 1 + scan.AttributeCount;
                if (scan.Depth > MaxDepth || nodes > MaxNodes) throw Limit();
            }
        }
        payload.Position = 0;
        using var xml = XmlReader.Create(payload, settings);
        return XDocument.Load(xml, LoadOptions.PreserveWhitespace).Root ?? throw new ReaderException(Unreadable);
    }

    private static ReaderException Limit() => new("This DOCX exceeds the preview’s reading limits. Choose a smaller or simpler copy.");

    private sealed class Reflow(XNamespace w, ZipArchive archive, Dictionary<string, string> rels, CancellationToken token)
    {
        private bool _omitted;
        private int _imageCount;

        internal DocxDocument ReadBody(XElement body)
        {
            var sections = new List<DocxSection>();
            var blocks = new List<DocxBlock>();
            var numberingFormats = ReadNumberingFormats();
            var listCounters = new Dictionary<(int NumId, int Ilvl), int>();
            var totalChars = 0;
            var sectionChars = 0;
            var units = 0;
            var inspected = 0;

            void AddBlock(DocxBlock block)
            {
                var chars = block.TextRuns.Sum(text => text.Length);
                if ((totalChars += chars) > MaxDocumentChars) throw Limit();
                if (blocks.Count > 0 && (block is DocxParagraph { HeadingLevel: > 0 } || blocks.Count == MaxSectionBlocks ||
                    sectionChars + chars > MaxSectionChars || units + block.VisualUnits > MaxSectionUnits))
                {
                    sections.Add(new DocxSection(blocks.ToArray()));
                    blocks.Clear();
                    sectionChars = units = 0;
                }
                blocks.Add(block);
                sectionChars += chars;
                units += block.VisualUnits;
            }

            foreach (var element in body.Elements())
            {
                token.ThrowIfCancellationRequested();
                if (++inspected > MaxBodyBlocks) throw Limit();

                if (element.Name == w + "p")
                {
                    var heading = Heading(element.Element(w + "pPr"));
                    var text = ParagraphText(element, MaxParagraphChars, allowFormatting: heading == 0);
                    if (!string.IsNullOrWhiteSpace(text))
                    {
                        var numPr = heading == 0 ? element.Element(w + "pPr")?.Element(w + "numPr") : null;
                        if (numPr is not null)
                        {
                            var ilvl = int.TryParse((string?)numPr.Element(w + "ilvl")?.Attribute(w + "val"), out var iv) ? iv : 0;
                            var numId = int.TryParse((string?)numPr.Element(w + "numId")?.Attribute(w + "val"), out var nv) ? nv : 0;
                            var fmt = numberingFormats.TryGetValue((numId, ilvl), out var f) ? f : "";
                            var trimmedText = text.TrimStart();
                            if (string.Equals(fmt, "bullet", StringComparison.OrdinalIgnoreCase))
                            {
                                if (!trimmedText.StartsWith("- ", StringComparison.Ordinal))
                                    text = "- " + trimmedText;
                            }
                            else
                            {
                                // decimal or unknown numbered format: emit an
                                // ordered marker with a running counter so the
                                // round-trip preserves list order/type.
                                var key = (numId, ilvl);
                                listCounters.TryGetValue(key, out var counter);
                                counter++;
                                listCounters[key] = counter;
                                if (!(trimmedText.Length > 2 && char.IsDigit(trimmedText[0]) && trimmedText[1] == '.'))
                                    text = $"{counter}. " + trimmedText;
                            }
                        }
                        else if (heading == 0)
                        {
                            listCounters.Clear();
                        }
                        AddBlock(new DocxParagraph(text, heading));
                    }
                    foreach (var img in ExtractParagraphImages(element))
                    {
                        AddBlock(img);
                    }
                }
                else if (element.Name == w + "tbl")
                {
                    var tbl = Table(element);
                    if (tbl is not null) AddBlock(tbl);
                }
                else if (element.Name == w + "sdt")
                {
                    // Extract structured document tag content (cover pages, TOC, callouts)
                    foreach (var innerP in element.Descendants(w + "p"))
                    {
                        var text = ParagraphText(innerP, MaxParagraphChars, allowFormatting: false);
                        if (!string.IsNullOrWhiteSpace(text)) AddBlock(new DocxParagraph(text, Heading(innerP.Element(w + "pPr"))));
                    }
                }
                else if (element.Name != w + "sectPr" && !IsMarker(element))
                {
                    _omitted = true;
                }
            }

            if (blocks.Count != 0) sections.Add(new DocxSection(blocks.ToArray()));
            if (sections.Count == 0) throw new ReaderException("No readable DOCX body text or simple tables were found in this file.");
            var layout = ParseSectionLayout(body.Element(w + "sectPr"));
            var footnotes = ReadFootnotes(rels);
            footnotes.AddRange(ReadEndnotes(rels));
            var comments = ReadComments(rels);
            var citationsJson = ReadCitationsJson();
            return new DocxDocument(
                sections.ToArray(),
                _omitted,
                layout,
                footnotes.Count > 0 ? footnotes : null,
                citationsJson,
                comments.Count > 0 ? comments : null);
        }

        private List<DocxFootnote> ReadFootnotes(Dictionary<string, string> relMap)
        {
            var list = new List<DocxFootnote>();
            try
            {
                var fnPath = relMap.Values.FirstOrDefault(p => p.EndsWith("footnotes.xml", StringComparison.OrdinalIgnoreCase)) ?? "word/footnotes.xml";
                var entry = archive.Entries.FirstOrDefault(e => e.FullName.Equals(fnPath, StringComparison.OrdinalIgnoreCase));
                if (entry is null || entry.Length > MaxMainPartBytes) return list;
                var root = ReadRoot(entry, token);
                foreach (var fn in root.Elements(w + "footnote"))
                {
                    if (!int.TryParse((string?)fn.Attribute(w + "id"), out var id) || id <= 0) continue;
                    var text = string.Join(" ", fn.Elements(w + "p")
                        .Select(p => ParagraphText(p, MaxParagraphChars, allowFormatting: false).Trim())
                        .Where(s => s.Length > 0));
                    if (text.Length > 0) list.Add(new DocxFootnote(id, text));
                }
            }
            catch { }
            return list;
        }

        private List<DocxFootnote> ReadEndnotes(Dictionary<string, string> relMap)
        {
            var list = new List<DocxFootnote>();
            try
            {
                var enPath = relMap.Values.FirstOrDefault(p => p.EndsWith("endnotes.xml", StringComparison.OrdinalIgnoreCase)) ?? "word/endnotes.xml";
                var entry = archive.Entries.FirstOrDefault(e => e.FullName.Equals(enPath, StringComparison.OrdinalIgnoreCase));
                if (entry is null || entry.Length > MaxMainPartBytes) return list;
                var root = ReadRoot(entry, token);
                foreach (var en in root.Elements(w + "endnote"))
                {
                    if (!int.TryParse((string?)en.Attribute(w + "id"), out var id) || id <= 0) continue;
                    var text = string.Join(" ", en.Elements(w + "p")
                        .Select(p => ParagraphText(p, MaxParagraphChars, allowFormatting: false).Trim())
                        .Where(s => s.Length > 0));
                    if (text.Length > 0) list.Add(new DocxFootnote(id, text, IsEndnote: true));
                }
            }
            catch { }
            return list;
        }

        private List<DocxComment> ReadComments(Dictionary<string, string> relMap)
        {
            var list = new List<DocxComment>();
            try
            {
                var cmPath = relMap.Values.FirstOrDefault(p => p.EndsWith("comments.xml", StringComparison.OrdinalIgnoreCase)) ?? "word/comments.xml";
                var entry = archive.Entries.FirstOrDefault(e => e.FullName.Equals(cmPath, StringComparison.OrdinalIgnoreCase));
                if (entry is null || entry.Length > MaxMainPartBytes) return list;
                var root = ReadRoot(entry, token);
                foreach (var cm in root.Elements(w + "comment"))
                {
                    if (!int.TryParse((string?)cm.Attribute(w + "id"), out var id) || id < 0) continue;
                    var author = (string?)cm.Attribute(w + "author");
                    if (string.IsNullOrWhiteSpace(author)) author = "Makaw";
                    var text = string.Join(" ", cm.Elements(w + "p")
                        .Select(p => ParagraphText(p, MaxParagraphChars, allowFormatting: false).Trim())
                        .Where(s => s.Length > 0));
                    list.Add(new DocxComment(id, author, text));
                }
            }
            catch { }
            return list;
        }

        /// <summary>Maps (numId, ilvl) → numFmt (bullet/decimal/…) from
        /// word/numbering.xml so ordered lists survive the round-trip
        /// instead of flattening to bullets.</summary>
        private Dictionary<(int NumId, int Ilvl), string> ReadNumberingFormats()
        {
            var map = new Dictionary<(int, int), string>();
            try
            {
                var entry = archive.Entries.FirstOrDefault(e => e.FullName.Equals("word/numbering.xml", StringComparison.OrdinalIgnoreCase));
                if (entry is null || entry.Length > MaxMainPartBytes) return map;
                var root = ReadRoot(entry, token);
                var abstractFormats = new Dictionary<int, Dictionary<int, string>>();
                foreach (var abs in root.Elements(w + "abstractNum"))
                {
                    if (!int.TryParse((string?)abs.Attribute(w + "abstractNumId"), out var absId)) continue;
                    var levels = new Dictionary<int, string>();
                    foreach (var lvl in abs.Elements(w + "lvl"))
                    {
                        var ilvl = int.TryParse((string?)lvl.Attribute(w + "ilvl"), out var iv) ? iv : 0;
                        var fmt = (string?)lvl.Element(w + "numFmt")?.Attribute(w + "val") ?? "";
                        levels[ilvl] = fmt;
                    }
                    abstractFormats[absId] = levels;
                }
                foreach (var num in root.Elements(w + "num"))
                {
                    if (!int.TryParse((string?)num.Attribute(w + "numId"), out var numId)) continue;
                    if (!int.TryParse((string?)num.Element(w + "abstractNumId")?.Attribute(w + "val"), out var absId)) continue;
                    if (!abstractFormats.TryGetValue(absId, out var levels)) continue;
                    foreach (var (ilvl, fmt) in levels)
                        map[(numId, ilvl)] = fmt;
                }
            }
            catch { }
            return map;
        }

        private string? ReadCitationsJson()
        {
            try
            {
                var entry = archive.Entries.FirstOrDefault(e => e.FullName.Equals("customXml/makaw-bib.json", StringComparison.OrdinalIgnoreCase));
                if (entry is null || entry.Length <= 0 || entry.Length > 512 * 1024) return null;
                using var sr = new StreamReader(entry.Open(), Encoding.UTF8);
                return sr.ReadToEnd();
            }
            catch { return null; }
        }

        private DocPageLayout? ParseSectionLayout(XElement? sectPr)
        {
            if (sectPr is null) return null;
            var pgSz = sectPr.Element(w + "pgSz");
            var pgMar = sectPr.Element(w + "pgMar");
            var colsEl = sectPr.Element(w + "cols");
            var paper = DocPaperSize.Letter;
            var orient = DocOrientation.Portrait;
            if (pgSz is not null)
            {
                if (string.Equals((string?)pgSz.Attribute(w + "orient"), "landscape", StringComparison.OrdinalIgnoreCase))
                    orient = DocOrientation.Landscape;
                if (int.TryParse((string?)pgSz.Attribute(w + "w"), out var tw) && int.TryParse((string?)pgSz.Attribute(w + "h"), out var th))
                {
                    var minDim = Math.Min(tw, th);
                    var maxDim = Math.Max(tw, th);
                    if (Math.Abs(minDim - 11906) < 250 && Math.Abs(maxDim - 16838) < 250) paper = DocPaperSize.A4;
                    else if (Math.Abs(minDim - 12240) < 250 && Math.Abs(maxDim - 20160) < 250) paper = DocPaperSize.Legal;
                }
            }
            double InFromTwips(XAttribute? attr, double fallback) =>
                int.TryParse((string?)attr, out var v) && v >= 360 ? Math.Round(v / 1440.0, 2) : fallback;
            var top = InFromTwips(pgMar?.Attribute(w + "top"), 1.0);
            var right = InFromTwips(pgMar?.Attribute(w + "right"), 1.0);
            var bottom = InFromTwips(pgMar?.Attribute(w + "bottom"), 1.0);
            var left = InFromTwips(pgMar?.Attribute(w + "left"), 1.0);
            var cols = int.TryParse((string?)colsEl?.Attribute(w + "num"), out var c) ? Math.Clamp(c, 1, 2) : 1;
            var differentFirstPage = sectPr.Element(w + "titlePg") is not null;

            var fontFamily = "Calibri";
            var fontSizePt = 11.0;
            var lineSpacing = 1.15;
            var spaceBeforePt = 0.0;
            var spaceAfterPt = 8.0;
            var firstIndentIn = 0.0;
            try
            {
                var stylesRel = rels.Values.FirstOrDefault(p => p.EndsWith("styles.xml", StringComparison.OrdinalIgnoreCase)) ?? "word/styles.xml";
                var stylesEntry = archive.Entries.FirstOrDefault(e => e.FullName.Equals(stylesRel, StringComparison.OrdinalIgnoreCase));
                if (stylesEntry is not null && stylesEntry.Length <= OfficePackageProbe.MaxMetadataBytes)
                {
                    var sRoot = ReadRoot(stylesEntry, token);
                    var styles = sRoot.Elements(w + "style").ToArray();
                    var normal = styles.FirstOrDefault(s =>
                        string.Equals((string?)s.Attribute(w + "styleId"), "Normal", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals((string?)s.Attribute(w + "default"), "1", StringComparison.Ordinal));
                    if (normal is not null)
                    {
                        var rFonts = normal.Element(w + "rPr")?.Element(w + "rFonts");
                        var ascii = (string?)rFonts?.Attribute(w + "ascii") ?? (string?)rFonts?.Attribute(w + "hAnsi");
                        if (!string.IsNullOrWhiteSpace(ascii)) fontFamily = ascii.Trim();

                        if (int.TryParse((string?)normal.Element(w + "rPr")?.Element(w + "sz")?.Attribute(w + "val"), out var halfPts) && halfPts >= 14)
                            fontSizePt = Math.Round(halfPts / 2.0, 1);

                        var sp = normal.Element(w + "pPr")?.Element(w + "spacing");
                        if (sp is not null)
                        {
                            if (int.TryParse((string?)sp.Attribute(w + "line"), out var lineTwips) && lineTwips >= 180)
                                lineSpacing = Math.Round(lineTwips / 240.0, 2);
                            if (int.TryParse((string?)sp.Attribute(w + "before"), out var beforeTwips) && beforeTwips >= 0)
                                spaceBeforePt = Math.Round(beforeTwips / 20.0, 1);
                            if (int.TryParse((string?)sp.Attribute(w + "after"), out var afterTwips) && afterTwips >= 0)
                                spaceAfterPt = Math.Round(afterTwips / 20.0, 1);
                        }
                    }

                    var indentStyle = styles.FirstOrDefault(s =>
                        string.Equals((string?)s.Attribute(w + "styleId"), "BodyIndent", StringComparison.OrdinalIgnoreCase));
                    if (int.TryParse((string?)indentStyle?.Element(w + "pPr")?.Element(w + "ind")?.Attribute(w + "firstLine"), out var firstTwips) && firstTwips > 0)
                        firstIndentIn = Math.Round(firstTwips / 1440.0, 2);
                }
            }
            catch { }

            var headerText = "";
            var footerText = "";
            var showPageNums = false;

            string? ResolvePartByRef(string refElemName, string fallbackPart)
            {
                var rid = (string?)sectPr.Element(w + refElemName)?.Attribute(R + "id");
                if (!string.IsNullOrEmpty(rid) && rels.TryGetValue(rid, out var target)) return target;
                return sectPr.Element(w + refElemName) is not null ? fallbackPart : null;
            }

            (string Text, bool HasPageNum) ReadHeaderOrFooter(string? zipPath)
            {
                if (string.IsNullOrEmpty(zipPath)) return ("", false);
                try
                {
                    var entry = archive.Entries.FirstOrDefault(e => e.FullName.Equals(zipPath, StringComparison.OrdinalIgnoreCase));
                    if (entry is null || entry.Length > OfficePackageProbe.MaxMetadataBytes) return ("", false);
                    var xRoot = ReadRoot(entry, token);
                    var sb = new StringBuilder();
                    foreach (var pEl in xRoot.Elements(w + "p"))
                    {
                        var t = ParagraphText(pEl, 512, allowFormatting: false).Trim();
                        if (t.Length > 0)
                        {
                            if (sb.Length > 0) sb.Append(' ');
                            sb.Append(t);
                        }
                    }
                    var pageNum = xRoot.Descendants(w + "fldSimple").Any(f => ((string?)f.Attribute(w + "instr") ?? "").Contains("PAGE", StringComparison.OrdinalIgnoreCase)) ||
                                  xRoot.Descendants(w + "instrText").Any(it => it.Value.Contains("PAGE", StringComparison.OrdinalIgnoreCase));
                    return (sb.ToString(), pageNum);
                }
                catch { return ("", false); }
            }

            var hdrPart = ResolvePartByRef("headerReference", "word/header1.xml");
            if (hdrPart is not null)
            {
                var (ht, hp) = ReadHeaderOrFooter(hdrPart);
                headerText = ht;
                if (hp) showPageNums = true;
            }
            var ftrPart = ResolvePartByRef("footerReference", "word/footer1.xml");
            if (ftrPart is not null)
            {
                var (ft, fp) = ReadHeaderOrFooter(ftrPart);
                footerText = ft;
                if (fp) showPageNums = true;
            }

            var preset = DocScholarlyPreset.Standard;
            if (cols == 2 && fontSizePt <= 10.5)
            {
                preset = DocScholarlyPreset.Ieee;
            }
            else if (lineSpacing >= 1.9 && fontFamily.Contains("Times", StringComparison.OrdinalIgnoreCase))
            {
                if (differentFirstPage && string.IsNullOrEmpty(headerText)) preset = DocScholarlyPreset.Chicago;
                else if (headerText.Equals("LastName", StringComparison.OrdinalIgnoreCase)) preset = DocScholarlyPreset.Mla9;
                else preset = DocScholarlyPreset.Apa7th;
            }

            return new DocPageLayout
            {
                Preset = preset,
                PaperSize = paper,
                Orientation = orient,
                MarginTopIn = top,
                MarginRightIn = right,
                MarginBottomIn = bottom,
                MarginLeftIn = left,
                Columns = cols,
                DefaultFontFamily = fontFamily,
                DefaultFontSizePt = fontSizePt,
                LineSpacing = lineSpacing,
                SpaceBeforePt = spaceBeforePt,
                SpaceAfterPt = spaceAfterPt,
                FirstLineIndentIn = firstIndentIn,
                HeaderText = headerText,
                FooterText = footerText,
                ShowPageNumbers = showPageNums,
                DifferentFirstPage = differentFirstPage,
            };
        }

        private IEnumerable<DocxImage> ExtractParagraphImages(XElement paragraph)
        {
            if (_imageCount >= MaxImagesPerDoc) yield break;

            var alt = paragraph.Descendants(Wp + "docPr")
                .Select(d => (string?)d.Attribute("descr") ?? (string?)d.Attribute("title") ?? (string?)d.Attribute("name"))
                .FirstOrDefault(s => !string.IsNullOrWhiteSpace(s));

            var rids = new List<string>();
            foreach (var blip in paragraph.Descendants(A + "blip"))
            {
                var id = blip.Attribute(R + "embed")?.Value ?? blip.Attribute(R + "link")?.Value;
                if (!string.IsNullOrEmpty(id)) rids.Add(id);
            }
            foreach (var vImg in paragraph.Descendants(Vml + "imagedata"))
            {
                var id = vImg.Attribute(R + "id")?.Value;
                if (!string.IsNullOrEmpty(id)) rids.Add(id);
            }

            foreach (var rid in rids.Distinct())
            {
                if (_imageCount >= MaxImagesPerDoc) yield break;
                if (!rels.TryGetValue(rid, out var targetPath)) continue;
                var ext = Path.GetExtension(targetPath).ToLowerInvariant();
                if (ext is not (".png" or ".jpg" or ".jpeg" or ".gif" or ".bmp" or ".webp")) continue;

                var entry = archive.Entries.FirstOrDefault(e => e.FullName.Equals(targetPath, StringComparison.OrdinalIgnoreCase));
                if (entry is null || entry.Length <= 0 || entry.Length > MaxSingleImageBytes) continue;

                using var s = entry.Open();
                using var ms = new MemoryStream();
                var buf = new byte[16 * 1024];
                var total = 0;
                var ok = true;
                while (true)
                {
                    token.ThrowIfCancellationRequested();
                    var read = s.Read(buf, 0, buf.Length);
                    if (read == 0) break;
                    if ((total += read) > MaxSingleImageBytes) { ok = false; break; }
                    ms.Write(buf, 0, read);
                }
                if (ok && ms.Length > 0)
                {
                    _imageCount++;
                    yield return new DocxImage(ms.ToArray(), Path.GetFileName(targetPath), string.IsNullOrWhiteSpace(alt) ? $"Figure {_imageCount}" : alt);
                }
            }
        }

        private int Heading(XElement? properties)
        {
            var outline = (string?)properties?.Element(w + "outlineLvl")?.Attribute(w + "val");
            if (outline is { Length: 1 } && outline[0] is >= '0' and <= '9') return outline[0] == '9' ? 0 : outline[0] - '0' + 1;
            var style = ((string?)properties?.Element(w + "pStyle")?.Attribute(w + "val"))?.ToUpperInvariant();
            if (style == "TITLE") return 1;
            return style is { Length: 8 } && style.StartsWith("HEADING", StringComparison.Ordinal) && style[7] is >= '1' and <= '9'
                ? style[7] - '0' : 0;
        }

        private string ParagraphText(XElement paragraph, int limit, bool allowFormatting)
        {
            var text = new StringBuilder();
            foreach (var node in paragraph.Elements())
            {
                token.ThrowIfCancellationRequested();
                if (node.Name == w + "r") AppendRun(text, node, limit, allowFormatting);
                else if (node.Name == M + "oMathPara")
                {
                    var tex = OmmlMathConverter.OmmlToLatex(node);
                    if (tex.Length > 0) Append(text, $"$$\n{tex}\n$$", limit);
                }
                else if (node.Name == M + "oMath")
                {
                    var tex = OmmlMathConverter.OmmlToLatex(node);
                    if (tex.Length > 0) Append(text, $"${tex}$", limit);
                }
                else if (node.Name == w + "hyperlink")
                {
                    var inner = new StringBuilder();
                    foreach (var item in node.Elements())
                    {
                        if (item.Name == w + "r") AppendRun(inner, item, limit, allowFormatting: false);
                    }
                    var innerText = inner.ToString();
                    var rid = (string?)node.Attribute(R + "id");
                    string? url = null;
                    if (!string.IsNullOrEmpty(rid) && rels.TryGetValue(rid, out var target))
                        url = target;
                    if (!string.IsNullOrEmpty(url) &&
                        Uri.TryCreate(url, UriKind.Absolute, out var uri) &&
                        uri.Scheme is "http" or "https" or "mailto" &&
                        innerText.Trim().Length > 0)
                    {
                        Append(text, $"[{innerText.Trim()}]({url})", limit);
                    }
                    else
                    {
                        Append(text, innerText, limit);
                    }
                }
                else if (node.Name == w + "ins")
                {
                    // Tracked insertions are accepted (viewed as final text).
                    foreach (var item in node.Elements())
                    {
                        if (item.Name == w + "r") AppendRun(text, item, limit, allowFormatting);
                    }
                }
                else if (node.Name == w + "del")
                {
                    // Tracked deletions are rejected (viewed as removed).
                }
                else if (node.Name == w + "commentRangeStart")
                {
                    var cid = (string?)node.Attribute(w + "id");
                    if (int.TryParse(cid, out var cmId) && cmId >= 0) Append(text, $"[^c{cmId}]", limit);
                }
                else if (node.Name == w + "commentRangeEnd")
                {
                    // Marker already emitted at range start.
                }
            }
            return text.ToString();
        }

        private void AppendRun(StringBuilder text, XElement run, int limit, bool allowFormatting)
        {
            var properties = run.Element(w + "rPr");
            if (On(properties?.Element(w + "vanish")) || On(properties?.Element(w + "webHidden")))
            {
                return;
            }
            foreach (var fnRef in run.Elements(w + "footnoteReference"))
            {
                var fnId = (string?)fnRef.Attribute(w + "id");
                if (int.TryParse(fnId, out var idNum) && idNum > 0) Append(text, $"[^{idNum}]", limit);
                return;
            }
            foreach (var enRef in run.Elements(w + "endnoteReference"))
            {
                var enId = (string?)enRef.Attribute(w + "id");
                if (int.TryParse(enId, out var enNum) && enNum > 0) Append(text, $"[^e{enNum}]", limit);
                return;
            }
            if (run.Elements(w + "commentReference").Any())
            {
                // Marker emitted at commentRangeStart; nothing to append here.
                return;
            }
            var runBuf = new StringBuilder();
            foreach (var node in run.Elements())
            {
                token.ThrowIfCancellationRequested();
                if (node.Name == w + "t")
                {
                    if (node.HasElements) throw new ReaderException(Unreadable);
                    runBuf.Append(node.Value);
                }
                else if (node.Name == w + "tab") runBuf.Append('\t');
                else if (node.Name == w + "br" || node.Name == w + "cr") runBuf.Append('\n');
                else if (node.Name == w + "noBreakHyphen") runBuf.Append('\u2011');
                else if (node.Name == w + "softHyphen") runBuf.Append('\u00ad');
            }

            var raw = runBuf.ToString();
            if (raw.Length == 0) return;
            if (allowFormatting && !raw.Contains('\n') && raw.Trim().Length > 0)
            {
                var isBold = On(properties?.Element(w + "b"));
                var isItalic = On(properties?.Element(w + "i"));
                var isStrike = On(properties?.Element(w + "strike"));
                var isUnderline = properties?.Element(w + "u") is { } uEl && (string?)uEl.Attribute(w + "val") is not ("none" or "0" or "false");
                var vert = (string?)properties?.Element(w + "vertAlign")?.Attribute(w + "val");
                if (vert == "superscript") raw = WrapTrimmedXml(raw, "<sup>", "</sup>");
                else if (vert == "subscript") raw = WrapTrimmedXml(raw, "<sub>", "</sub>");
                if (isUnderline) raw = WrapTrimmedXml(raw, "<u>", "</u>");
                if (isStrike) raw = WrapTrimmed(raw, "~~");
                if (isBold && !raw.Contains('*')) raw = WrapTrimmed(raw, "**");
                else if (isItalic && !raw.Contains('*')) raw = WrapTrimmed(raw, "*");
            }
            Append(text, raw, limit);
        }

        private static string WrapTrimmedXml(string s, string open, string close)
        {
            var lead = s.Length - s.TrimStart().Length;
            var trail = s.Length - s.TrimEnd().Length;
            var core = s.Trim();
            return $"{s[..lead]}{open}{core}{close}{s[(s.Length - trail)..]}";
        }

        private static string WrapTrimmed(string s, string marker)
        {
            var lead = s.Length - s.TrimStart().Length;
            var trail = s.Length - s.TrimEnd().Length;
            var core = s.Trim();
            return $"{s[..lead]}{marker}{core}{marker}{s[(s.Length - trail)..]}";
        }

        private DocxTable? Table(XElement table)
        {
            var rows = table.Elements(w + "tr").Take(MaxTableRows + 1).ToArray();
            if (rows.Length > MaxTableRows) throw Limit();
            if (rows.Length == 0) return null;

            var parsedRows = new List<(List<string> Cells, bool IsHeader)>(rows.Length);
            var maxCols = 0;
            var tableChars = 0;

            foreach (var row in rows)
            {
                token.ThrowIfCancellationRequested();
                var cells = row.Elements(w + "tc").Take(MaxTableColumns).ToArray();
                if (cells.Length == 0) continue;
                var values = new List<string>(cells.Length);
                foreach (var cell in cells)
                {
                    var text = new StringBuilder();
                    var first = true;
                    foreach (var paragraph in cell.Elements(w + "p"))
                    {
                        token.ThrowIfCancellationRequested();
                        if (!first) Append(text, "\n", MaxCellChars);
                        Append(text, ParagraphText(paragraph, MaxCellChars - text.Length, allowFormatting: false), MaxCellChars);
                        first = false;
                    }
                    if ((tableChars += text.Length) > MaxSectionChars) break;
                    values.Add(text.ToString());
                }
                if (values.Count > maxCols) maxCols = values.Count;
                parsedRows.Add((values, On(row.Element(w + "trPr")?.Element(w + "tblHeader"))));
            }

            if (maxCols == 0) return null;
            var normalized = parsedRows.Select(r =>
            {
                while (r.Cells.Count < maxCols) r.Cells.Add("");
                return new DocxRow(r.Cells.ToArray(), r.IsHeader);
            }).ToArray();

            return normalized.Any(row => row.Cells.Any(text => !string.IsNullOrWhiteSpace(text)))
                ? new DocxTable(normalized)
                : null;
        }

        private bool IsMarker(XElement node) => node.Name == w + "bookmarkStart" || node.Name == w + "bookmarkEnd" || node.Name == w + "proofErr";

        private bool On(XElement? property) => property is not null && (string?)property.Attribute(w + "val") is not ("0" or "off" or "false");

        private static void Append(StringBuilder output, string value, int limit)
        {
            if (value.Length > limit - output.Length) value = value[..Math.Max(0, limit - output.Length)];
            output.Append(value);
        }
    }
}
