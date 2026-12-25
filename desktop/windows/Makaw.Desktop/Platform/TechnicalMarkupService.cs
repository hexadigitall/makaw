using System.Net;
using System.Text;
using System.Text.RegularExpressions;
using System.Xml;
using System.Xml.Linq;
using System.Xml.Xsl;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

internal sealed record MhtmlDocument(string Title, string ContentLocation, string BodyHtml, int PartCount);

/// <summary>
/// Pure-.NET technical markup renderer (29 web/markup/XML formats), XXE-safe XslCompiledTransform runner,
/// and RFC 2557 MHTML multipart/related packer/unpacker.
/// </summary>
internal static partial class TechnicalMarkupService
{
    private const int MaxInputChars = 2 * 1024 * 1024;
    private const int MaxBlocks = 2500;

    static TechnicalMarkupService()
    {
        Encoding.RegisterProvider(CodePagesEncodingProvider.Instance);
    }

    internal static IReadOnlyList<PdfExportBlock> BuildPreviewBlocks(string extension, string? content)
    {
        if (string.IsNullOrEmpty(content)) return [];
        var ext = extension.Trim().TrimStart('.').ToLowerInvariant();
        if (ext is "md" or "markdown")
            return DocxWriter.BuildPdfBlocks(content);

        var source = content.Length > MaxInputChars ? content[..MaxInputChars] : content;

        return ext switch
        {
            "rst" => ParseRst(source),
            "adoc" or "asciidoc" => ParseAsciiDoc(source),
            "org" => ParseOrg(source),
            "wiki" or "mediawiki" => ParseMediaWiki(source),
            "textile" => ParseTextile(source),
            "pod" => ParsePod(source),
            "man" or "roff" or "troff" or "groff" => ParseManRoff(source),
            "html" or "htm" or "xhtml" or "mhtml" or "mht" => ParseHtml(source),
            "docbook" or "dita" or "xml" or "xsl" or "xslt" or "sgml" => ParseStructuredXmlOrSgml(source, ext),
            _ => DocxWriter.BuildPdfBlocks(source),
        };
    }

    private static string[] SplitLines(string text) =>
        text.Replace("\r\n", "\n", StringComparison.Ordinal).Replace('\r', '\n').Split('\n');

    private static IReadOnlyList<PdfExportBlock> ParseRst(string text)
    {
        var blocks = new List<PdfExportBlock>();
        var lines = SplitLines(text);
        var para = new List<string>();
        void FlushPara()
        {
            if (para.Count == 0) return;
            blocks.Add(new(PdfExportBlockKind.Paragraph, string.Join(" ", para).Trim()));
            para.Clear();
        }

        for (var i = 0; i < lines.Length && blocks.Count < MaxBlocks; i++)
        {
            var line = lines[i];
            var trim = line.Trim();
            if (trim.Length == 0) { FlushPara(); continue; }

            // Check next line for RST underline (= - ~ ^ ")
            if (i + 1 < lines.Length)
            {
                var nextTrim = lines[i + 1].Trim();
                if (nextTrim.Length >= 3 && nextTrim.Length >= trim.Length - 2 &&
                    nextTrim.All(c => c == nextTrim[0]) && nextTrim[0] is '=' or '-' or '~' or '^' or '"')
                {
                    FlushPara();
                    var kind = nextTrim[0] switch
                    {
                        '=' => PdfExportBlockKind.Heading1,
                        '-' => PdfExportBlockKind.Heading2,
                        _ => PdfExportBlockKind.Heading3,
                    };
                    blocks.Add(new(kind, trim));
                    i++;
                    continue;
                }
            }

            if (trim.StartsWith(".. ", StringComparison.Ordinal))
            {
                FlushPara();
                var m = Regex.Match(trim, @"^\.\.\s+(note|warning|tip|important|code-block|code)::\s*(.*)$", RegexOptions.IgnoreCase);
                if (m.Success)
                {
                    var directive = m.Groups[1].Value.ToUpperInvariant();
                    var arg = m.Groups[2].Value.Trim();
                    var collected = new List<string>();
                    if (arg.Length > 0) collected.Add(arg);
                    while (i + 1 < lines.Length && (lines[i + 1].StartsWith("   ") || lines[i + 1].StartsWith('\t') || string.IsNullOrWhiteSpace(lines[i + 1])))
                    {
                        i++;
                        if (!string.IsNullOrWhiteSpace(lines[i])) collected.Add(lines[i].Trim());
                    }
                    blocks.Add(new(PdfExportBlockKind.Callout, $"{directive}: {string.Join(" ", collected)}".TrimEnd(':', ' ')));
                    continue;
                }
            }

            if (Regex.IsMatch(trim, @"^(\*|-|\d+\.)\s+(.+)$"))
            {
                FlushPara();
                blocks.Add(new(PdfExportBlockKind.ListItem, Regex.Replace(trim, @"^(\*|-|\d+\.)\s+", "")));
                continue;
            }

            para.Add(trim);
        }
        FlushPara();
        return blocks;
    }

    private static IReadOnlyList<PdfExportBlock> ParseAsciiDoc(string text)
    {
        var blocks = new List<PdfExportBlock>();
        var lines = SplitLines(text);
        var para = new List<string>();
        var inCode = false;
        var codeLines = new List<string>();
        void FlushPara()
        {
            if (para.Count == 0) return;
            blocks.Add(new(PdfExportBlockKind.Paragraph, string.Join(" ", para).Trim()));
            para.Clear();
        }

        foreach (var raw in lines)
        {
            if (blocks.Count >= MaxBlocks) break;
            var trim = raw.Trim();
            if (trim is "----" or "....")
            {
                FlushPara();
                if (!inCode) { inCode = true; codeLines.Clear(); }
                else
                {
                    inCode = false;
                    if (codeLines.Count > 0) blocks.Add(new(PdfExportBlockKind.Callout, string.Join("\n", codeLines)));
                }
                continue;
            }
            if (inCode) { codeLines.Add(raw); continue; }
            if (trim.Length == 0) { FlushPara(); continue; }
            if (trim.StartsWith("//", StringComparison.Ordinal)) continue;

            var hm = Regex.Match(trim, @"^(={1,4})\s+(.+)$");
            if (hm.Success)
            {
                FlushPara();
                var k = hm.Groups[1].Value.Length switch
                {
                    1 => PdfExportBlockKind.Heading1,
                    2 => PdfExportBlockKind.Heading2,
                    _ => PdfExportBlockKind.Heading3,
                };
                blocks.Add(new(k, hm.Groups[2].Value.Trim()));
                continue;
            }
            if (Regex.IsMatch(trim, @"^(NOTE|TIP|IMPORTANT|WARNING|CAUTION):\s*", RegexOptions.IgnoreCase))
            {
                FlushPara();
                blocks.Add(new(PdfExportBlockKind.Callout, trim));
                continue;
            }
            if (Regex.IsMatch(trim, @"^(\*+|\.+|-)\s+(.+)$"))
            {
                FlushPara();
                blocks.Add(new(PdfExportBlockKind.ListItem, Regex.Replace(trim, @"^(\*+|\.+|-)\s+", "")));
                continue;
            }
            if (trim.StartsWith('|'))
            {
                FlushPara();
                blocks.Add(new(PdfExportBlockKind.TableRow, trim.Trim('|').Trim()));
                continue;
            }
            para.Add(trim);
        }
        FlushPara();
        return blocks;
    }

    private static IReadOnlyList<PdfExportBlock> ParseOrg(string text)
    {
        var blocks = new List<PdfExportBlock>();
        var lines = SplitLines(text);
        var para = new List<string>();
        void FlushPara()
        {
            if (para.Count == 0) return;
            blocks.Add(new(PdfExportBlockKind.Paragraph, string.Join(" ", para).Trim()));
            para.Clear();
        }

        foreach (var raw in lines)
        {
            if (blocks.Count >= MaxBlocks) break;
            var trim = raw.Trim();
            if (trim.Length == 0) { FlushPara(); continue; }
            if (trim.StartsWith("#+TITLE:", StringComparison.OrdinalIgnoreCase))
            {
                FlushPara();
                blocks.Add(new(PdfExportBlockKind.Heading1, trim[8..].Trim()));
                continue;
            }
            if (trim.StartsWith("#+", StringComparison.Ordinal))
            {
                FlushPara();
                blocks.Add(new(PdfExportBlockKind.Callout, trim[2..].Trim()));
                continue;
            }
            if (trim.StartsWith('#')) continue;

            var hm = Regex.Match(trim, @"^(\*{1,4})\s+(.+)$");
            if (hm.Success)
            {
                FlushPara();
                var k = hm.Groups[1].Value.Length switch
                {
                    1 => PdfExportBlockKind.Heading1,
                    2 => PdfExportBlockKind.Heading2,
                    _ => PdfExportBlockKind.Heading3,
                };
                blocks.Add(new(k, hm.Groups[2].Value.Trim()));
                continue;
            }
            if (Regex.IsMatch(trim, @"^(-|\+|\d+[\.)])\s+"))
            {
                FlushPara();
                blocks.Add(new(PdfExportBlockKind.ListItem, Regex.Replace(trim, @"^(-|\+|\d+[\.)])\s+", "")));
                continue;
            }
            if (trim.StartsWith('|'))
            {
                FlushPara();
                blocks.Add(new(PdfExportBlockKind.TableRow, trim.Trim('|').Trim()));
                continue;
            }
            para.Add(trim);
        }
        FlushPara();
        return blocks;
    }

    private static IReadOnlyList<PdfExportBlock> ParseMediaWiki(string text)
    {
        var blocks = new List<PdfExportBlock>();
        foreach (var raw in SplitLines(text))
        {
            if (blocks.Count >= MaxBlocks) break;
            var trim = raw.Trim();
            if (trim.Length == 0) continue;

            var hm = Regex.Match(trim, @"^(={1,4})\s*(.+?)\s*\1$");
            if (hm.Success)
            {
                var k = hm.Groups[1].Value.Length switch
                {
                    1 => PdfExportBlockKind.Heading1,
                    2 => PdfExportBlockKind.Heading2,
                    _ => PdfExportBlockKind.Heading3,
                };
                blocks.Add(new(k, CleanWikiInline(hm.Groups[2].Value)));
                continue;
            }
            if (trim.StartsWith('*') || trim.StartsWith('#'))
            {
                blocks.Add(new(PdfExportBlockKind.ListItem, CleanWikiInline(trim.TrimStart('*', '#').Trim())));
                continue;
            }
            blocks.Add(new(PdfExportBlockKind.Paragraph, CleanWikiInline(trim)));
        }
        return blocks;
    }

    private static string CleanWikiInline(string s)
    {
        s = Regex.Replace(s, @"\[\[[^\]|]+\|([^\]]+)\]\]", "$1");
        s = Regex.Replace(s, @"\[\[([^\]]+)\]\]", "$1");
        s = s.Replace("'''", "", StringComparison.Ordinal).Replace("''", "", StringComparison.Ordinal);
        return s.Trim();
    }

    private static IReadOnlyList<PdfExportBlock> ParseTextile(string text)
    {
        var blocks = new List<PdfExportBlock>();
        foreach (var raw in SplitLines(text))
        {
            if (blocks.Count >= MaxBlocks) break;
            var trim = raw.Trim();
            if (trim.Length == 0) continue;
            var hm = Regex.Match(trim, @"^h([1-6])\.\s+(.+)$", RegexOptions.IgnoreCase);
            if (hm.Success)
            {
                var lvl = int.Parse(hm.Groups[1].Value);
                var k = lvl == 1 ? PdfExportBlockKind.Heading1 : lvl == 2 ? PdfExportBlockKind.Heading2 : PdfExportBlockKind.Heading3;
                blocks.Add(new(k, hm.Groups[2].Value.Trim()));
                continue;
            }
            if (trim.StartsWith("bq.", StringComparison.OrdinalIgnoreCase))
            {
                blocks.Add(new(PdfExportBlockKind.Callout, trim[3..].Trim()));
                continue;
            }
            if (Regex.IsMatch(trim, @"^(\*+|#+)\s+"))
            {
                blocks.Add(new(PdfExportBlockKind.ListItem, Regex.Replace(trim, @"^(\*+|#+)\s+", "")));
                continue;
            }
            blocks.Add(new(PdfExportBlockKind.Paragraph, trim));
        }
        return blocks;
    }

    private static IReadOnlyList<PdfExportBlock> ParsePod(string text)
    {
        var blocks = new List<PdfExportBlock>();
        var para = new List<string>();
        void FlushPara()
        {
            if (para.Count == 0) return;
            blocks.Add(new(PdfExportBlockKind.Paragraph, StripPodFormatting(string.Join(" ", para).Trim())));
            para.Clear();
        }

        foreach (var raw in SplitLines(text))
        {
            if (blocks.Count >= MaxBlocks) break;
            var trim = raw.Trim();
            if (trim.Length == 0) { FlushPara(); continue; }
            if (trim.StartsWith("=head1", StringComparison.OrdinalIgnoreCase)) { FlushPara(); blocks.Add(new(PdfExportBlockKind.Heading1, StripPodFormatting(trim[6..].Trim()))); continue; }
            if (trim.StartsWith("=head2", StringComparison.OrdinalIgnoreCase)) { FlushPara(); blocks.Add(new(PdfExportBlockKind.Heading2, StripPodFormatting(trim[6..].Trim()))); continue; }
            if (trim.StartsWith("=head", StringComparison.OrdinalIgnoreCase)) { FlushPara(); blocks.Add(new(PdfExportBlockKind.Heading3, StripPodFormatting(Regex.Replace(trim, @"^=head\d+\s*", "")))); continue; }
            if (trim.StartsWith("=item", StringComparison.OrdinalIgnoreCase)) { FlushPara(); blocks.Add(new(PdfExportBlockKind.ListItem, StripPodFormatting(trim[5..].Trim()))); continue; }
            if (trim.StartsWith("=over", StringComparison.OrdinalIgnoreCase) ||
                trim.StartsWith("=back", StringComparison.OrdinalIgnoreCase) ||
                trim.StartsWith("=pod", StringComparison.OrdinalIgnoreCase) ||
                trim.StartsWith("=cut", StringComparison.OrdinalIgnoreCase))
            {
                FlushPara();
                continue;
            }
            para.Add(trim);
        }
        FlushPara();
        return blocks;
    }

    private static string StripPodFormatting(string s) =>
        Regex.Replace(s, @"[BCIFL]<([^>]*)>", "$1");

    private static IReadOnlyList<PdfExportBlock> ParseManRoff(string text)
    {
        var blocks = new List<PdfExportBlock>();
        var para = new List<string>();
        void FlushPara()
        {
            if (para.Count == 0) return;
            blocks.Add(new(PdfExportBlockKind.Paragraph, CleanRoff(string.Join(" ", para).Trim())));
            para.Clear();
        }

        foreach (var raw in SplitLines(text))
        {
            if (blocks.Count >= MaxBlocks) break;
            var trim = raw.Trim();
            if (trim.Length == 0 || trim.StartsWith(@".""", StringComparison.Ordinal) || trim.StartsWith(@"'\""", StringComparison.Ordinal))
            {
                FlushPara();
                continue;
            }
            if (trim.StartsWith(".TH ", StringComparison.OrdinalIgnoreCase))
            {
                FlushPara();
                blocks.Add(new(PdfExportBlockKind.Heading1, CleanRoff(trim[4..]).Replace("\"", "", StringComparison.Ordinal)));
                continue;
            }
            if (trim.StartsWith(".SH ", StringComparison.OrdinalIgnoreCase))
            {
                FlushPara();
                blocks.Add(new(PdfExportBlockKind.Heading2, CleanRoff(trim[4..]).Replace("\"", "", StringComparison.Ordinal)));
                continue;
            }
            if (trim.StartsWith(".SS ", StringComparison.OrdinalIgnoreCase))
            {
                FlushPara();
                blocks.Add(new(PdfExportBlockKind.Heading3, CleanRoff(trim[4..]).Replace("\"", "", StringComparison.Ordinal)));
                continue;
            }
            if (trim is ".PP" or ".LP" or ".P") { FlushPara(); continue; }
            if (trim.StartsWith(".TP", StringComparison.OrdinalIgnoreCase) || trim.StartsWith(".IP", StringComparison.OrdinalIgnoreCase))
            {
                FlushPara();
                var rest = trim.Length > 3 ? CleanRoff(trim[3..]).Trim() : "";
                if (rest.Length > 0) blocks.Add(new(PdfExportBlockKind.ListItem, rest));
                continue;
            }
            if (trim.StartsWith(".B ", StringComparison.OrdinalIgnoreCase) || trim.StartsWith(".I ", StringComparison.OrdinalIgnoreCase))
            {
                para.Add(CleanRoff(trim[3..]));
                continue;
            }
            if (trim.StartsWith('.')) continue;
            para.Add(trim);
        }
        FlushPara();
        return blocks;
    }

    private static string CleanRoff(string s)
    {
        s = Regex.Replace(s, @"\\f[BIPR]|\\f\([^)]{2}", "");
        s = s.Replace("\\-", "-", StringComparison.Ordinal).Replace("\\&", "", StringComparison.Ordinal);
        return s.Trim();
    }

    private static IReadOnlyList<PdfExportBlock> ParseHtml(string html)
    {
        var blocks = new List<PdfExportBlock>();
        var cleaned = Regex.Replace(html, @"<(script|style)[^>]*>[\s\S]*?</\1>", "", RegexOptions.IgnoreCase);

        var titleMatch = Regex.Match(cleaned, @"<title[^>]*>([\s\S]*?)</title>", RegexOptions.IgnoreCase);
        if (titleMatch.Success)
        {
            var title = CleanHtmlFragment(titleMatch.Groups[1].Value);
            if (title.Length > 0) blocks.Add(new(PdfExportBlockKind.Heading1, title));
        }

        var tokenMatches = Regex.Matches(cleaned, @"<(h[1-3]|p|li|blockquote|pre|tr)\b[^>]*>([\s\S]*?)</\1>", RegexOptions.IgnoreCase);
        foreach (Match m in tokenMatches)
        {
            if (blocks.Count >= MaxBlocks) break;
            var tag = m.Groups[1].Value.ToLowerInvariant();
            var inner = CleanHtmlFragment(m.Groups[2].Value);
            if (inner.Length == 0) continue;

            var kind = tag switch
            {
                "h1" => PdfExportBlockKind.Heading1,
                "h2" => PdfExportBlockKind.Heading2,
                "h3" => PdfExportBlockKind.Heading3,
                "li" => PdfExportBlockKind.ListItem,
                "blockquote" or "pre" => PdfExportBlockKind.Callout,
                "tr" => PdfExportBlockKind.TableRow,
                _ => PdfExportBlockKind.Paragraph,
            };
            blocks.Add(new(kind, inner));
        }

        if (blocks.Count == 0)
        {
            var stripped = CleanHtmlFragment(cleaned);
            if (stripped.Length > 0)
                blocks.Add(new(PdfExportBlockKind.Paragraph, stripped));
        }

        return blocks;
    }

    private static string CleanHtmlFragment(string s)
    {
        s = Regex.Replace(s, @"<br\s*/?>", " ", RegexOptions.IgnoreCase);
        s = Regex.Replace(s, @"<[^>]+>", " ");
        s = WebUtility.HtmlDecode(s);
        return Regex.Replace(s, @"\s+", " ").Trim();
    }

    private static IReadOnlyList<PdfExportBlock> ParseStructuredXmlOrSgml(string text, string ext)
    {
        var blocks = new List<PdfExportBlock>();
        try
        {
            using var sr = new StringReader(text);
            using var xr = XmlReader.Create(sr, new XmlReaderSettings
            {
                DtdProcessing = DtdProcessing.Prohibit,
                XmlResolver = null,
            });
            var doc = XDocument.Load(xr);
            if (doc.Root is not null)
            {
                WalkXmlBlocks(doc.Root, blocks, 1);
                if (blocks.Count > 0) return blocks;
            }
        }
        catch
        {
            // Fallback for SGML or partial XML fragments while typing
        }

        foreach (var raw in SplitLines(Regex.Replace(text, @"<[^>]+>", "\n")))
        {
            if (blocks.Count >= MaxBlocks) break;
            var trim = WebUtility.HtmlDecode(raw).Trim();
            if (trim.Length > 0) blocks.Add(new(PdfExportBlockKind.Paragraph, trim));
        }
        if (blocks.Count == 0 && ext.Length > 0)
            blocks.Add(new(PdfExportBlockKind.Paragraph, text.Trim()));
        return blocks;
    }

    private static void WalkXmlBlocks(XElement el, List<PdfExportBlock> blocks, int depth)
    {
        if (blocks.Count >= MaxBlocks) return;
        var local = el.Name.LocalName.ToLowerInvariant();
        if (local is "title" or "shortdesc" or "subtitle")
        {
            var txt = Regex.Replace(el.Value, @"\s+", " ").Trim();
            if (txt.Length > 0)
            {
                var k = depth <= 2 ? PdfExportBlockKind.Heading1 : depth == 3 ? PdfExportBlockKind.Heading2 : PdfExportBlockKind.Heading3;
                blocks.Add(new(k, txt));
            }
            return;
        }
        if (local is "para" or "p" or "simpara")
        {
            var txt = Regex.Replace(el.Value, @"\s+", " ").Trim();
            if (txt.Length > 0) blocks.Add(new(PdfExportBlockKind.Paragraph, txt));
            return;
        }
        if (local is "note" or "warning" or "caution" or "programlisting" or "codeblock")
        {
            var txt = Regex.Replace(el.Value, @"\s+", " ").Trim();
            if (txt.Length > 0) blocks.Add(new(PdfExportBlockKind.Callout, txt));
            return;
        }
        if (local is "listitem" or "li")
        {
            var txt = Regex.Replace(el.Value, @"\s+", " ").Trim();
            if (txt.Length > 0) blocks.Add(new(PdfExportBlockKind.ListItem, txt));
            return;
        }
        if (!el.HasElements)
        {
            var txt = Regex.Replace(el.Value, @"\s+", " ").Trim();
            if (txt.Length > 0)
                blocks.Add(new(PdfExportBlockKind.Paragraph, $"{el.Name.LocalName}: {txt}"));
            return;
        }
        foreach (var child in el.Elements())
            WalkXmlBlocks(child, blocks, depth + 1);
    }

    internal static string ApplyXsltTransform(string xmlContent, string xsltContent)
    {
        if (string.IsNullOrWhiteSpace(xmlContent))
            throw new ReaderException("XML source document is empty.");
        if (string.IsNullOrWhiteSpace(xsltContent))
            throw new ReaderException("XSLT stylesheet is empty.");

        var readerSettings = new XmlReaderSettings
        {
            DtdProcessing = DtdProcessing.Prohibit,
            XmlResolver = null,
            MaxCharactersInDocument = 8 * 1024 * 1024,
        };

        try
        {
            var transform = new XslCompiledTransform();
            using (var xslReader = XmlReader.Create(new StringReader(xsltContent), readerSettings))
            {
                // Disable document() and script blocks for untrusted stylesheets.
                transform.Load(xslReader, XsltSettings.Default, stylesheetResolver: null);
            }

            var outSb = new StringBuilder();
            var writerSettings = transform.OutputSettings?.Clone() ?? new XmlWriterSettings();
            writerSettings.Indent = true;

            using (var xmlReader = XmlReader.Create(new StringReader(xmlContent), readerSettings))
            using (var writer = XmlWriter.Create(outSb, writerSettings))
            {
                transform.Transform(xmlReader, arguments: null, writer);
            }
            return outSb.ToString();
        }
        catch (Exception ex) when (ex is XmlException or XsltException or InvalidOperationException)
        {
            throw new ReaderException($"XSLT transform error: {ex.Message}");
        }
    }

    internal static MhtmlDocument UnpackMhtml(string raw)
    {
        if (string.IsNullOrWhiteSpace(raw))
            return new("Untitled MHTML", "", "", 0);

        var normalized = raw.Replace("\r\n", "\n", StringComparison.Ordinal).Replace('\r', '\n');
        var headerEnd = normalized.IndexOf("\n\n", StringComparison.Ordinal);
        var topHeaders = headerEnd > 0 ? normalized[..headerEnd] : "";
        var body = headerEnd > 0 ? normalized[(headerEnd + 2)..] : normalized;

        var title = ExtractMimeHeader(topHeaders, "Subject");
        var location = ExtractMimeHeader(topHeaders, "Content-Location");
        var contentType = ExtractMimeHeader(topHeaders, "Content-Type");
        var cte = ExtractMimeHeader(topHeaders, "Content-Transfer-Encoding");

        var boundaryMatch = Regex.Match(contentType, @"boundary\s*=\s*""?([^""\s;]+)""?", RegexOptions.IgnoreCase);
        if (!boundaryMatch.Success)
        {
            var decoded = DecodeMimeBody(body, cte);
            return new(string.IsNullOrWhiteSpace(title) ? "Web Snapshot" : title, location, decoded, 1);
        }

        var boundary = "--" + boundaryMatch.Groups[1].Value;
        var chunks = body.Split(boundary, StringSplitOptions.None);
        string? bestHtml = null;
        string? fallbackText = null;
        var partCount = 0;

        foreach (var chunk in chunks)
        {
            var trimmed = chunk.TrimStart('\n');
            if (trimmed.Length == 0 || trimmed.StartsWith("--", StringComparison.Ordinal)) continue;
            partCount++;
            var pSep = trimmed.IndexOf("\n\n", StringComparison.Ordinal);
            if (pSep < 0) continue;
            var pHeaders = trimmed[..pSep];
            var pBody = trimmed[(pSep + 2)..].TrimEnd('\n');
            var pType = ExtractMimeHeader(pHeaders, "Content-Type").ToLowerInvariant();
            var pEnc = ExtractMimeHeader(pHeaders, "Content-Transfer-Encoding");
            var pLoc = ExtractMimeHeader(pHeaders, "Content-Location");

            if (pType.Contains("text/html", StringComparison.Ordinal))
            {
                bestHtml ??= DecodeMimeBody(pBody, pEnc);
                if (string.IsNullOrWhiteSpace(location) && !string.IsNullOrWhiteSpace(pLoc))
                    location = pLoc;
            }
            else if (pType.Contains("text/plain", StringComparison.Ordinal))
            {
                fallbackText ??= DecodeMimeBody(pBody, pEnc);
            }
        }

        return new(
            string.IsNullOrWhiteSpace(title) ? "Web Snapshot" : title,
            location,
            bestHtml ?? fallbackText ?? body,
            Math.Max(1, partCount));
    }

    internal static string PackMhtml(string title, string htmlOrText, string contentLocation = "https://makaw.local/document.html")
    {
        var safeTitle = (title ?? "Web Snapshot").Replace("\r", " ", StringComparison.Ordinal).Replace("\n", " ", StringComparison.Ordinal).Trim();
        if (safeTitle.Length == 0) safeTitle = "Web Snapshot";
        var safeLocation = string.IsNullOrWhiteSpace(contentLocation) ? "https://makaw.local/document.html" : contentLocation.Trim();
        var body = htmlOrText ?? "";
        if (!body.Contains("<html", StringComparison.OrdinalIgnoreCase) && !body.Contains("<body", StringComparison.OrdinalIgnoreCase))
        {
            body = $"<!DOCTYPE html>\n<html><head><meta charset=\"utf-8\"><title>{WebUtility.HtmlEncode(safeTitle)}</title></head>\n<body>\n{body}\n</body></html>";
        }

        var boundary = "----=_Makaw_MHTML_" + DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
        var sb = new StringBuilder();
        sb.Append("From: <saved-by-Makaw>\r\n");
        sb.Append($"Subject: {safeTitle}\r\n");
        sb.Append($"Date: {DateTimeOffset.UtcNow:R}\r\n");
        sb.Append("MIME-Version: 1.0\r\n");
        sb.Append($"Content-Location: {safeLocation}\r\n");
        sb.Append($"Content-Type: multipart/related; boundary=\"{boundary}\"; type=\"text/html\"\r\n\r\n");
        sb.Append($"--{boundary}\r\n");
        sb.Append("Content-Type: text/html; charset=\"utf-8\"\r\n");
        sb.Append("Content-Transfer-Encoding: quoted-printable\r\n");
        sb.Append($"Content-Location: {safeLocation}\r\n\r\n");
        sb.Append(EncodeQuotedPrintable(body));
        sb.Append($"\r\n--{boundary}--\r\n");
        return sb.ToString();
    }

    private static string ExtractMimeHeader(string headers, string name)
    {
        var unfolded = Regex.Replace(headers, @"\n[ \t]+", " ");
        foreach (var line in unfolded.Split('\n'))
        {
            var colon = line.IndexOf(':');
            if (colon <= 0) continue;
            var key = line[..colon].Trim();
            if (key.Equals(name, StringComparison.OrdinalIgnoreCase))
                return line[(colon + 1)..].Trim();
        }
        return "";
    }

    internal static string DecodeMimeBody(string rawBody, string transferEncoding)
    {
        var enc = (transferEncoding ?? "").Trim().ToLowerInvariant();
        if (enc == "base64")
        {
            try
            {
                var compact = Regex.Replace(rawBody, @"\s+", "");
                return Encoding.UTF8.GetString(Convert.FromBase64String(compact));
            }
            catch { return rawBody; }
        }
        if (enc == "quoted-printable")
        {
            return DecodeQuotedPrintable(rawBody);
        }
        return rawBody;
    }

    internal static string DecodeQuotedPrintable(string input)
    {
        var unwrapped = input.Replace("=\r\n", "", StringComparison.Ordinal).Replace("=\n", "", StringComparison.Ordinal);
        var bytes = new List<byte>(unwrapped.Length);
        for (var i = 0; i < unwrapped.Length; i++)
        {
            if (unwrapped[i] == '=' && i + 2 < unwrapped.Length &&
                int.TryParse(unwrapped.AsSpan(i + 1, 2), System.Globalization.NumberStyles.HexNumber, null, out var b))
            {
                bytes.Add((byte)b);
                i += 2;
            }
            else
            {
                bytes.Add((byte)unwrapped[i]);
            }
        }
        return Encoding.UTF8.GetString(bytes.ToArray());
    }

    internal static string EncodeQuotedPrintable(string text)
    {
        var bytes = Encoding.UTF8.GetBytes(text);
        var sb = new StringBuilder(bytes.Length + 32);
        var col = 0;
        for (var i = 0; i < bytes.Length; i++)
        {
            var b = bytes[i];
            if (b == '\r') continue;
            if (b == '\n') { sb.Append("\r\n"); col = 0; continue; }

            string token;
            if ((b >= 33 && b <= 60) || (b >= 62 && b <= 126) || b == ' ' || b == '\t')
            {
                token = ((char)b).ToString();
            }
            else
            {
                token = $"={b:X2}";
            }

            if (col + token.Length >= 75)
            {
                sb.Append("=\r\n");
                col = 0;
            }
            sb.Append(token);
            col += token.Length;
        }
        return sb.ToString();
    }
}
