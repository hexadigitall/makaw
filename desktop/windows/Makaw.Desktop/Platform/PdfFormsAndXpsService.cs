using System.Globalization;
using System.IO.Compression;
using System.Net;
using System.Text;
using System.Text.RegularExpressions;
using System.Xml;
using System.Xml.Linq;
using Makaw.Desktop.Domain;
using UglyToad.PdfPig;
using UglyToad.PdfPig.Tokens;

namespace Makaw.Desktop.Platform;

internal sealed record PdfFormField(string Name, string Value);

internal sealed record PdfConformanceReport(
    string FileName,
    string PdfVersion,
    int PageCount,
    string? PdfAProfile,
    string? PdfXProfile,
    string? PdfEProfile,
    string? PdfUaProfile,
    bool IsTagged,
    string? Language,
    bool HasAcroForm,
    IReadOnlyList<string> FormFieldNames,
    IReadOnlyList<PdfFormField> FormValues)
{
    public string SummaryBadge
    {
        get
        {
            var standards = new List<string>();
            if (!string.IsNullOrEmpty(PdfAProfile)) standards.Add(PdfAProfile);
            if (!string.IsNullOrEmpty(PdfXProfile)) standards.Add(PdfXProfile);
            if (!string.IsNullOrEmpty(PdfEProfile)) standards.Add(PdfEProfile);
            if (!string.IsNullOrEmpty(PdfUaProfile)) standards.Add(PdfUaProfile);
            if (standards.Count == 0) standards.Add($"PDF {PdfVersion}");
            if (IsTagged) standards.Add("Tagged");
            if (FormFieldNames.Count > 0) standards.Add($"{FormFieldNames.Count} form field(s)");
            return string.Join(" · ", standards);
        }
    }
}

/// <summary>
/// Pure-.NET PDF conformance inspector (PDF/A, PDF/X, PDF/E, PDF/UA, Tagged PDF/AcroForm),
/// FDF/XFDF form-data CRUD, and XPS/OXPS FixedPage XML-to-SVG renderer (zero external dependencies).
/// </summary>
internal static class PdfFormsAndXpsService
{
    private const long MaxPdfInspectBytes = 64L * 1024 * 1024;
    private const long MaxXpsEntryBytes = 12L * 1024 * 1024;
    private const int MaxXpsPages = 150;

    internal static PdfConformanceReport InspectPdfConformance(string path)
    {
        var full = Path.GetFullPath(path);
        if (FileExclusionFilter.ShouldExclude(full))
            throw new ReaderException("This file is excluded by Makaw’s privacy rules.");

        var info = new FileInfo(full);
        if (!info.Exists)
            throw new ReaderException("PDF file does not exist.");
        if (info.Length > MaxPdfInspectBytes)
            throw new ReaderException("PDF exceeds 64 MB conformance inspection limit.");

        var version = "1.7";
        var pageCount = 0;
        var isTagged = false;
        string? language = null;
        var hasAcroForm = false;
        var fieldNames = new List<string>();
        var fieldValues = new List<PdfFormField>();

        using (var pdf = PdfDocument.Open(full))
        {
            version = pdf.Version.ToString("0.0", CultureInfo.InvariantCulture);
            pageCount = pdf.NumberOfPages;

            if (pdf.Structure?.Catalog?.CatalogDictionary is { } cat)
            {
                if (cat.ContainsKey(NameToken.Create("StructTreeRoot")))
                    isTagged = true;

                if (cat.TryGet<DictionaryToken>(NameToken.Create("MarkInfo"), out var markInfo) &&
                    markInfo.TryGet<BooleanToken>(NameToken.Create("Marked"), out var marked) &&
                    marked.Data)
                {
                    isTagged = true;
                }

                if (cat.TryGet<StringToken>(NameToken.Create("Lang"), out var langTok) &&
                    !string.IsNullOrWhiteSpace(langTok.Data))
                {
                    language = langTok.Data.Trim();
                }

                if (cat.ContainsKey(NameToken.Create("AcroForm")))
                    hasAcroForm = true;
            }

            try
            {
                if (pdf.TryGetForm(out var form))
                {
                    hasAcroForm = true;
                    foreach (var field in form.Fields.Take(200))
                    {
                        var name = field.Information.PartialName ?? field.Information.MappingName ?? $"Field{fieldNames.Count + 1}";
                        if (!string.IsNullOrWhiteSpace(name))
                        {
                            fieldNames.Add(name);
                            var val = field.ToString() ?? "";
                            fieldValues.Add(new PdfFormField(name, val));
                        }
                    }
                }
            }
            catch
            {
                // AcroForm structure can vary across legacy writers; fall back to token scan below.
            }
        }

        // Scan raw bytes (bounded) for XMP conformance identifiers & fallback dictionary tags.
        var rawText = ReadPdfMetadataAscii(full);
        var pdfA = ExtractPdfAProfile(rawText);
        var pdfX = ExtractTagValue(rawText, @"pdfxid:GTS_PDFXVersion|GTS_PDFXVersion");
        var pdfEPart = ExtractTagValue(rawText, @"pdfeid:part");
        var pdfE = string.IsNullOrEmpty(pdfEPart) ? null : $"PDF/E-{pdfEPart}";
        var pdfUaPart = ExtractTagValue(rawText, @"pdfuaid:part");
        var pdfUa = string.IsNullOrEmpty(pdfUaPart) ? null : $"PDF/UA-{pdfUaPart}";

        if (!isTagged && (Regex.IsMatch(rawText, @"/Marked\s+true\b", RegexOptions.IgnoreCase) ||
                          rawText.Contains("/StructTreeRoot", StringComparison.Ordinal)))
        {
            isTagged = true;
        }

        if (string.IsNullOrEmpty(language))
        {
            var langMatch = Regex.Match(rawText, @"/Lang\s*\(([^)]+)\)");
            if (langMatch.Success) language = langMatch.Groups[1].Value.Trim();
        }

        if (!hasAcroForm && rawText.Contains("/AcroForm", StringComparison.Ordinal))
            hasAcroForm = true;

        if (fieldNames.Count == 0 && hasAcroForm)
        {
            foreach (Match m in Regex.Matches(rawText, @"/T\s*\(([^)]{1,120})\)"))
            {
                var n = UnescapePdfString(m.Groups[1].Value);
                if (!string.IsNullOrWhiteSpace(n) && !fieldNames.Contains(n, StringComparer.OrdinalIgnoreCase))
                    fieldNames.Add(n);
            }
        }

        return new PdfConformanceReport(
            Path.GetFileName(full),
            version,
            pageCount,
            pdfA,
            pdfX,
            pdfE,
            pdfUa,
            isTagged,
            language,
            hasAcroForm,
            fieldNames,
            fieldValues);
    }

    private static string ReadPdfMetadataAscii(string path)
    {
        using var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
        var len = fs.Length;
        const int slice = 512 * 1024;
        if (len <= slice * 2)
        {
            var buf = new byte[(int)len];
            fs.ReadExactly(buf);
            return Encoding.UTF8.GetString(buf);
        }

        var head = new byte[slice];
        fs.ReadExactly(head);
        fs.Seek(-slice, SeekOrigin.End);
        var tail = new byte[slice];
        fs.ReadExactly(tail);
        return Encoding.UTF8.GetString(head) + "\n" + Encoding.UTF8.GetString(tail);
    }

    private static string? ExtractPdfAProfile(string xmp)
    {
        var part = ExtractTagValue(xmp, @"pdfaid:part");
        if (string.IsNullOrEmpty(part)) return null;
        var conf = ExtractTagValue(xmp, @"pdfaid:conformance") ?? "";
        return $"PDF/A-{part}{conf}";
    }

    private static string? ExtractTagValue(string xmlText, string tagPattern)
    {
        var elMatch = Regex.Match(xmlText, $@"<(?:{tagPattern})\b[^>]*>([^<]+)</(?:{tagPattern})>", RegexOptions.IgnoreCase);
        if (elMatch.Success) return WebUtility.HtmlDecode(elMatch.Groups[1].Value).Trim();

        var attrMatch = Regex.Match(xmlText, $@"(?:{tagPattern})\s*=\s*[""']([^""']+)[""']", RegexOptions.IgnoreCase);
        return attrMatch.Success ? WebUtility.HtmlDecode(attrMatch.Groups[1].Value).Trim() : null;
    }

    // ---------- FDF Form Data CRUD ----------

    internal static (string? TargetPdf, IReadOnlyList<PdfFormField> Fields) ParseFdf(string content)
    {
        if (string.IsNullOrWhiteSpace(content))
            return (null, []);

        string? targetPdf = null;
        var fMatch = Regex.Match(content, @"/F\s*\(((?:\\.|[^\\()])*)\)");
        if (fMatch.Success)
            targetPdf = UnescapePdfString(fMatch.Groups[1].Value);

        var fields = new List<PdfFormField>();
        foreach (Match dict in Regex.Matches(content, @"<<([\s\S]*?)>>"))
        {
            var body = dict.Groups[1].Value;
            var tMatch = Regex.Match(body, @"/T\s*\(((?:\\.|[^\\()])*)\)");
            if (!tMatch.Success) continue;

            var name = UnescapePdfString(tMatch.Groups[1].Value);
            var val = "";
            var vMatch = Regex.Match(body, @"/V\s*\(((?:\\.|[^\\()])*)\)");
            if (vMatch.Success)
            {
                val = UnescapePdfString(vMatch.Groups[1].Value);
            }
            else
            {
                var vNameMatch = Regex.Match(body, @"/V\s*/([^\s/><\[\]()]+)");
                if (vNameMatch.Success) val = vNameMatch.Groups[1].Value;
            }

            if (!string.IsNullOrWhiteSpace(name))
                fields.Add(new PdfFormField(name, val));
        }

        return (targetPdf, fields);
    }

    internal static string SerializeFdf(IReadOnlyList<PdfFormField> fields, string? targetPdf = null)
    {
        var sb = new StringBuilder();
        sb.AppendLine("%FDF-1.2");
        sb.AppendLine("1 0 obj");
        sb.AppendLine("<<");
        sb.AppendLine("/FDF <<");
        if (!string.IsNullOrWhiteSpace(targetPdf))
            sb.AppendLine($"/F ({EscapePdfString(targetPdf)})");
        sb.AppendLine("/Fields [");
        foreach (var field in fields)
        {
            if (string.IsNullOrWhiteSpace(field.Name)) continue;
            sb.AppendLine($"<< /T ({EscapePdfString(field.Name)}) /V ({EscapePdfString(field.Value)}) >>");
        }
        sb.AppendLine("]");
        sb.AppendLine(">>");
        sb.AppendLine(">>");
        sb.AppendLine("endobj");
        sb.AppendLine("trailer");
        sb.AppendLine("<< /Root 1 0 R >>");
        sb.AppendLine("%%EOF");
        return sb.ToString();
    }

    internal static void SaveFdf(string path, IReadOnlyList<PdfFormField> fields, string? targetPdf = null)
    {
        var full = Path.GetFullPath(path);
        if (FileExclusionFilter.ShouldExclude(full))
            throw new ReaderException("This file path is excluded by Makaw’s privacy rules.");
        WriteTextAtomic(full, SerializeFdf(fields, targetPdf));
    }

    // ---------- XFDF Form Data CRUD (XXE-safe) ----------

    internal static (string? TargetPdf, IReadOnlyList<PdfFormField> Fields) ParseXfdf(Stream stream)
    {
        using var sr = new StreamReader(stream, Encoding.UTF8, detectEncodingFromByteOrderMarks: true, leaveOpen: true);
        return ParseXfdf(sr.ReadToEnd());
    }

    internal static (string? TargetPdf, IReadOnlyList<PdfFormField> Fields) ParseXfdf(string xml)
    {
        if (string.IsNullOrWhiteSpace(xml))
            return (null, []);

        var doc = LoadXmlSafe(xml);
        var targetPdf = doc.Descendants().FirstOrDefault(e => e.Name.LocalName == "f")?.Attribute("href")?.Value?.Trim();
        var fields = new List<PdfFormField>();

        foreach (var fieldEl in doc.Descendants().Where(e => e.Name.LocalName == "field"))
        {
            var path = BuildXfdfFieldPath(fieldEl);
            var valueEls = fieldEl.Elements().Where(e => e.Name.LocalName == "value").ToArray();
            if (valueEls.Length == 0)
            {
                if (!fieldEl.Elements().Any(e => e.Name.LocalName == "field") && !string.IsNullOrWhiteSpace(path))
                    fields.Add(new PdfFormField(path, ""));
                continue;
            }

            var joined = string.Join(", ", valueEls.Select(v => v.Value.Trim()));
            if (!string.IsNullOrWhiteSpace(path))
                fields.Add(new PdfFormField(path, joined));
        }

        return (targetPdf, fields);
    }

    private static string BuildXfdfFieldPath(XElement fieldEl)
    {
        var parts = new Stack<string>();
        XElement? cur = fieldEl;
        while (cur is not null && cur.Name.LocalName == "field")
        {
            var n = cur.Attribute("name")?.Value?.Trim();
            if (!string.IsNullOrEmpty(n)) parts.Push(n);
            cur = cur.Parent;
        }
        return string.Join(".", parts);
    }

    internal static string SerializeXfdf(IReadOnlyList<PdfFormField> fields, string? targetPdf = null)
    {
        var xfdfNs = XNamespace.Get("http://ns.adobe.com/xfdf/");
        var fieldsEl = new XElement(xfdfNs + "fields");
        foreach (var f in fields)
        {
            if (string.IsNullOrWhiteSpace(f.Name)) continue;
            fieldsEl.Add(new XElement(xfdfNs + "field",
                new XAttribute("name", f.Name.Trim()),
                new XElement(xfdfNs + "value", f.Value ?? "")));
        }

        var root = new XElement(xfdfNs + "xfdf",
            new XAttribute(XNamespace.Xmlns + "space", "preserve"));
        if (!string.IsNullOrWhiteSpace(targetPdf))
            root.Add(new XElement(xfdfNs + "f", new XAttribute("href", targetPdf)));
        root.Add(fieldsEl);

        var doc = new XDocument(new XDeclaration("1.0", "utf-8", null), root);
        return doc.ToString(SaveOptions.None);
    }

    internal static void SaveXfdf(string path, IReadOnlyList<PdfFormField> fields, string? targetPdf = null)
    {
        var full = Path.GetFullPath(path);
        if (FileExclusionFilter.ShouldExclude(full))
            throw new ReaderException("This file path is excluded by Makaw’s privacy rules.");
        WriteTextAtomic(full, SerializeXfdf(fields, targetPdf));
    }

    // ---------- XPS / OXPS Fixed Paper to SVG Pages ----------

    internal static IReadOnlyList<string> ReadXpsAsSvgPages(Stream stream)
    {
        using var zip = new ZipArchive(stream, ZipArchiveMode.Read, leaveOpen: true);
        var fpageEntries = DiscoverXpsPageEntries(zip);
        if (fpageEntries.Count == 0)
            throw new ReaderException("No readable FixedPage (.fpage) pages were found in this XPS/OXPS package.");

        var svgPages = new List<string>(fpageEntries.Count);
        foreach (var entry in fpageEntries.Take(MaxXpsPages))
        {
            var doc = ReadZipXmlSafe(entry);
            svgPages.Add(ConvertFixedPageToSvg(doc));
        }
        return svgPages;
    }

    private static List<ZipArchiveEntry> DiscoverXpsPageEntries(ZipArchive zip)
    {
        var ordered = new List<ZipArchiveEntry>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        var fdseqEntry = FindEntry(zip, "FixedDocumentSequence.fdseq") ?? FindEntry(zip, "FixedDocSeq.fdseq");
        if (fdseqEntry is not null)
        {
            try
            {
                var fdseqDoc = ReadZipXmlSafe(fdseqEntry);
                foreach (var docRef in fdseqDoc.Descendants().Where(e => e.Name.LocalName == "DocumentReference"))
                {
                    var fdocSrc = docRef.Attribute("Source")?.Value?.TrimStart('/');
                    if (string.IsNullOrEmpty(fdocSrc)) continue;
                    var fdocEntry = FindEntry(zip, fdocSrc);
                    if (fdocEntry is null) continue;
                    var fdocDir = Path.GetDirectoryName(fdocEntry.FullName)?.Replace('\\', '/') ?? "";
                    var fdocXml = ReadZipXmlSafe(fdocEntry);
                    foreach (var pageContent in fdocXml.Descendants().Where(e => e.Name.LocalName == "PageContent"))
                    {
                        var pageSrc = pageContent.Attribute("Source")?.Value;
                        if (string.IsNullOrEmpty(pageSrc)) continue;
                        var resolved = ResolveOpcPath(fdocDir, pageSrc);
                        var pageEntry = FindEntry(zip, resolved);
                        if (pageEntry is not null && seen.Add(pageEntry.FullName))
                            ordered.Add(pageEntry);
                    }
                }
            }
            catch
            {
                // Fallback to extension discovery below if custom manifest differs.
            }
        }

        if (ordered.Count == 0)
        {
            ordered.AddRange(zip.Entries
                .Where(e => e.FullName.EndsWith(".fpage", StringComparison.OrdinalIgnoreCase) && !FileExclusionFilter.ShouldExclude(e.FullName))
                .OrderBy(e => e.FullName, NaturalSortComparer.Instance));
        }

        return ordered;
    }

    private static string ConvertFixedPageToSvg(XDocument fpage)
    {
        var root = fpage.Root ?? throw new ReaderException("Invalid FixedPage XML.");
        var width = ParseInvariant(root.Attribute("Width")?.Value, 816);
        var height = ParseInvariant(root.Attribute("Height")?.Value, 1056);

        var sb = new StringBuilder();
        sb.AppendLine(CultureInfo.InvariantCulture,
            $"<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 {width:0.##} {height:0.##}\">");
        sb.AppendLine(CultureInfo.InvariantCulture,
            $"  <rect x=\"0\" y=\"0\" width=\"{width:0.##}\" height=\"{height:0.##}\" fill=\"#FFFFFF\" stroke=\"#CBD5E1\" stroke-width=\"1\" />");

        AppendXpsChildren(root, sb);
        sb.AppendLine("</svg>");
        return sb.ToString();
    }

    private static void AppendXpsChildren(XElement parent, StringBuilder sb)
    {
        foreach (var el in parent.Elements())
        {
            var tag = el.Name.LocalName;
            if (tag == "Canvas")
            {
                var tx = el.Attribute("RenderTransform")?.Value;
                var opened = false;
                if (!string.IsNullOrWhiteSpace(tx))
                {
                    var parts = tx.Split([',', ' '], StringSplitOptions.RemoveEmptyEntries);
                    if (parts.Length == 6 &&
                        double.TryParse(parts[0], NumberStyles.Float, CultureInfo.InvariantCulture, out _) &&
                        double.TryParse(parts[4], NumberStyles.Float, CultureInfo.InvariantCulture, out _) &&
                        double.TryParse(parts[5], NumberStyles.Float, CultureInfo.InvariantCulture, out _))
                    {
                        sb.AppendLine($"  <g transform=\"matrix({string.Join(' ', parts)})\">");
                        opened = true;
                    }
                }
                AppendXpsChildren(el, sb);
                if (opened) sb.AppendLine("  </g>");
            }
            else if (tag == "Path")
            {
                var data = el.Attribute("Data")?.Value?.Trim();
                if (string.IsNullOrEmpty(data)) continue;
                var fill = NormalizeXpsColor(el.Attribute("Fill")?.Value, "none");
                var stroke = NormalizeXpsColor(el.Attribute("Stroke")?.Value, "#1E293B");
                var thickness = ParseInvariant(el.Attribute("StrokeThickness")?.Value, 1.0);
                sb.AppendLine(CultureInfo.InvariantCulture,
                    $"  <path d=\"{WebUtility.HtmlEncode(data)}\" fill=\"{fill}\" stroke=\"{stroke}\" stroke-width=\"{thickness:0.##}\" />");
            }
            else if (tag == "Glyphs")
            {
                var text = el.Attribute("UnicodeString")?.Value;
                if (string.IsNullOrEmpty(text)) continue;
                var x = ParseInvariant(el.Attribute("OriginX")?.Value, 48);
                var y = ParseInvariant(el.Attribute("OriginY")?.Value, 64);
                var size = ParseInvariant(el.Attribute("FontRenderingEmSize")?.Value, 14);
                var fill = NormalizeXpsColor(el.Attribute("Fill")?.Value, "#0F172A");
                sb.AppendLine(CultureInfo.InvariantCulture,
                    $"  <text x=\"{x:0.##}\" y=\"{y:0.##}\" font-size=\"{size:0.##}\" font-family=\"Segoe UI, sans-serif\" fill=\"{fill}\">{WebUtility.HtmlEncode(text)}</text>");
            }
        }
    }

    private static string NormalizeXpsColor(string? raw, string fallback)
    {
        if (string.IsNullOrWhiteSpace(raw)) return fallback;
        var s = raw.Trim();
        if (s.StartsWith('#') && s.Length == 9)
            return "#" + s.Substring(3); // Strip leading AA from #AARRGGBB to SVG #RRGGBB
        if (s.StartsWith('#') && s.Length == 7)
            return s;
        return fallback;
    }

    private static string ResolveOpcPath(string baseDir, string href)
    {
        var clean = href.Trim().Replace('\\', '/');
        if (clean.StartsWith('/')) return clean.TrimStart('/');
        return string.IsNullOrEmpty(baseDir) ? clean : $"{baseDir}/{clean}";
    }

    private static ZipArchiveEntry? FindEntry(ZipArchive zip, string path)
    {
        var norm = path.Replace('\\', '/').TrimStart('/');
        return zip.GetEntry(norm)
            ?? zip.Entries.FirstOrDefault(e => e.FullName.Replace('\\', '/').TrimStart('/').Equals(norm, StringComparison.OrdinalIgnoreCase));
    }

    private static XDocument ReadZipXmlSafe(ZipArchiveEntry entry)
    {
        if (entry.Length > MaxXpsEntryBytes)
            throw new ReaderException("XPS entry exceeds 12 MB safety limit.");
        using var s = entry.Open();
        using var sr = new StreamReader(s, Encoding.UTF8, detectEncodingFromByteOrderMarks: true);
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

    private static string UnescapePdfString(string raw) =>
        raw.Replace(@"\\", "\0", StringComparison.Ordinal)
           .Replace(@"\(", "(", StringComparison.Ordinal)
           .Replace(@"\)", ")", StringComparison.Ordinal)
           .Replace(@"\n", "\n", StringComparison.Ordinal)
           .Replace(@"\r", "\r", StringComparison.Ordinal)
           .Replace(@"\t", "\t", StringComparison.Ordinal)
           .Replace("\0", "\\", StringComparison.Ordinal);

    private static string EscapePdfString(string raw) =>
        (raw ?? "")
            .Replace("\\", @"\\", StringComparison.Ordinal)
            .Replace("(", @"\(", StringComparison.Ordinal)
            .Replace(")", @"\)", StringComparison.Ordinal)
            .Replace("\r", "", StringComparison.Ordinal)
            .Replace("\n", @"\n", StringComparison.Ordinal);

    private static double ParseInvariant(string? raw, double fallback) =>
        double.TryParse(raw, NumberStyles.Float, CultureInfo.InvariantCulture, out var val) ? val : fallback;

    private static void WriteTextAtomic(string fullPath, string content)
    {
        var dir = Path.GetDirectoryName(fullPath) ?? ".";
        Directory.CreateDirectory(dir);
        var tmp = Path.Combine(dir, $".tmp-{Path.GetFileName(fullPath)}-{Guid.NewGuid():N}");
        File.WriteAllText(tmp, content, new UTF8Encoding(false));
        File.Move(tmp, fullPath, overwrite: true);
    }
}
