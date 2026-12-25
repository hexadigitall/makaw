using System.Buffers.Binary;
using System.Formats.Tar;
using System.IO.Compression;
using System.Net;
using System.Text;
using System.Text.RegularExpressions;
using System.Xml;
using System.Xml.Linq;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

internal sealed record LegacyComicInspection(
    string FormatName,
    string ContainerSignature,
    IReadOnlyList<string> Entries,
    bool IsActuallyZip,
    string SummaryNote);

/// <summary>
/// Pure-.NET TAR Comic (.cbt) packer/reader, legacy comic inspector (.cbr/.cb7/.cba),
/// EPUB repacker/saver, FictionBook 2 (.fb2) full CRUD, and DRM-free PalmDB/MOBI/AZW/TCR reader.
/// Never circumvents DRM — encrypted e-books fail closed cleanly with an explicit message.
/// </summary>
internal static class ShelfEbookAndComicService
{
    private const long MaxPalmFileBytes = 64L * 1024 * 1024;
    private const long MaxComicPageBytes = 24L * 1024 * 1024;
    private static readonly string[] ImageExts = [".png", ".jpg", ".jpeg", ".webp", ".gif", ".bmp"];

    // ==================== 1. EPUB REPACKER & SAVER ====================

    internal static void SaveEpub(string path, EpubBook book)
    {
        var full = Path.GetFullPath(path);
        if (FileExclusionFilter.ShouldExclude(full))
            throw new ReaderException("This file path is excluded by Makaw’s privacy rules.");

        var dir = Path.GetDirectoryName(full) ?? ".";
        Directory.CreateDirectory(dir);
        var tmp = Path.Combine(dir, $".tmp-epub-{Guid.NewGuid():N}");

        try
        {
            using (var fs = new FileStream(tmp, FileMode.Create, FileAccess.ReadWrite, FileShare.None))
            using (var zip = new ZipArchive(fs, ZipArchiveMode.Create, leaveOpen: false))
            {
                // EPUB spec requires uncompressed mimetype as the very first entry.
                var mime = zip.CreateEntry("mimetype", CompressionLevel.NoCompression);
                using (var mw = new StreamWriter(mime.Open(), new UTF8Encoding(false)))
                    mw.Write("application/epub+zip");

                WriteZipText(zip, "META-INF/container.xml",
                    "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n" +
                    "<container version=\"1.0\" xmlns=\"urn:oasis:names:tc:opendocument:xmlns:container\">\n" +
                    "  <rootfiles><rootfile full-path=\"OEBPS/content.opf\" media-type=\"application/oebps-package+xml\"/></rootfiles>\n" +
                    "</container>");

                var chapters = book.Chapters.Count > 0
                    ? book.Chapters
                    : [new EpubChapter("Chapter 1", [new EpubBlock(IsHeading: false, "")])];

                var bookUid = $"makaw-{Guid.NewGuid():N}";
                var manifestSb = new StringBuilder();
                var spineSb = new StringBuilder();
                var navSb = new StringBuilder();
                var imgIndex = 0;

                for (var i = 0; i < chapters.Count; i++)
                {
                    var ch = chapters[i];
                    var chHref = $"ch{i + 1:D3}.xhtml";
                    var chId = $"ch{i + 1:D3}";
                    manifestSb.AppendLine($"    <item id=\"{chId}\" href=\"{chHref}\" media-type=\"application/xhtml+xml\"/>");
                    spineSb.AppendLine($"    <itemref idref=\"{chId}\"/>");
                    navSb.AppendLine($"      <li><a href=\"{chHref}\">{WebUtility.HtmlEncode(ch.Title)}</a></li>");

                    var bodySb = new StringBuilder();
                    bodySb.AppendLine($"  <h1>{WebUtility.HtmlEncode(ch.Title)}</h1>");
                    var skippedFirstMatchingTitle = false;
                    foreach (var b in ch.Blocks)
                    {
                        if (b.ImageBytes is { Length: > 0 } imgBytes)
                        {
                            var imgName = $"images/img{++imgIndex:D3}.png";
                            manifestSb.AppendLine($"    <item id=\"img{imgIndex:D3}\" href=\"{imgName}\" media-type=\"image/png\"/>");
                            var imgEntry = zip.CreateEntry($"OEBPS/{imgName}", CompressionLevel.Optimal);
                            using (var isw = imgEntry.Open()) isw.Write(imgBytes, 0, imgBytes.Length);
                            bodySb.AppendLine($"  <p><img src=\"{imgName}\" alt=\"{WebUtility.HtmlEncode(b.ImageAlt ?? "")}\"/></p>");
                            continue;
                        }

                        if (!skippedFirstMatchingTitle && b.IsHeading &&
                            string.Equals(b.Text.Trim(), ch.Title.Trim(), StringComparison.Ordinal))
                        {
                            skippedFirstMatchingTitle = true;
                            continue;
                        }

                        if (b.IsCode)
                            bodySb.AppendLine($"  <pre>{WebUtility.HtmlEncode(b.Text)}</pre>");
                        else if (b.IsHeading)
                            bodySb.AppendLine($"  <h2>{WebUtility.HtmlEncode(b.Text)}</h2>");
                        else if (b.Text.StartsWith("• ", StringComparison.Ordinal))
                            bodySb.AppendLine($"  <p>{WebUtility.HtmlEncode(b.Text)}</p>");
                        else if (!string.IsNullOrWhiteSpace(b.Text))
                            bodySb.AppendLine($"  <p>{WebUtility.HtmlEncode(b.Text)}</p>");
                    }

                    var xhtml =
                        "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n" +
                        "<html xmlns=\"http://www.w3.org/1999/xhtml\">\n" +
                        $"<head><title>{WebUtility.HtmlEncode(ch.Title)}</title></head>\n" +
                        "<body>\n" + bodySb + "</body>\n</html>";
                    WriteZipText(zip, $"OEBPS/{chHref}", xhtml);
                }

                var navDoc =
                    "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n" +
                    "<html xmlns=\"http://www.w3.org/1999/xhtml\" xmlns:epub=\"http://www.idpf.org/2007/ops\">\n" +
                    $"<head><title>{WebUtility.HtmlEncode(book.Title)}</title></head>\n" +
                    "<body><nav epub:type=\"toc\"><h1>Table of Contents</h1><ol>\n" +
                    navSb + "</ol></nav></body>\n</html>";
                WriteZipText(zip, "OEBPS/nav.xhtml", navDoc);

                var opf =
                    "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n" +
                    "<package xmlns=\"http://www.idpf.org/2007/opf\" version=\"3.0\" unique-identifier=\"BookId\">\n" +
                    "  <metadata xmlns:dc=\"http://purl.org/dc/elements/1.1/\">\n" +
                    $"    <dc:identifier id=\"BookId\">{bookUid}</dc:identifier>\n" +
                    $"    <dc:title>{WebUtility.HtmlEncode(string.IsNullOrWhiteSpace(book.Title) ? Path.GetFileNameWithoutExtension(full) : book.Title)}</dc:title>\n" +
                    $"    <dc:creator>{WebUtility.HtmlEncode(string.IsNullOrWhiteSpace(book.Author) ? "Makaw Shelf" : book.Author)}</dc:creator>\n" +
                    "    <dc:language>en</dc:language>\n" +
                    $"    <meta property=\"dcterms:modified\">{DateTimeOffset.UtcNow:yyyy-MM-ddTHH:mm:ssZ}</meta>\n" +
                    "  </metadata>\n" +
                    "  <manifest>\n" +
                    "    <item id=\"nav\" href=\"nav.xhtml\" media-type=\"application/xhtml+xml\" properties=\"nav\"/>\n" +
                    manifestSb +
                    "  </manifest>\n" +
                    "  <spine>\n" +
                    spineSb +
                    "  </spine>\n" +
                    "</package>";
                WriteZipText(zip, "OEBPS/content.opf", opf);
            }

            File.Move(tmp, full, overwrite: true);
        }
        catch
        {
            try { if (File.Exists(tmp)) File.Delete(tmp); } catch { }
            throw;
        }
    }

    // ==================== 2. FICTIONBOOK 2 (.fb2) FULL CRUD ====================

    internal static EpubBook ReadFb2AsEpubBook(string fileName, Stream stream)
    {
        using var sr = new StreamReader(stream, Encoding.UTF8, detectEncodingFromByteOrderMarks: true, leaveOpen: true);
        var xml = sr.ReadToEnd();
        var doc = LoadXmlSafe(xml);

        var binaries = new Dictionary<string, byte[]>(StringComparer.OrdinalIgnoreCase);
        foreach (var bin in doc.Descendants().Where(e => e.Name.LocalName == "binary"))
        {
            var id = bin.Attribute("id")?.Value?.Trim();
            if (string.IsNullOrEmpty(id)) continue;
            try
            {
                var rawB64 = Regex.Replace(bin.Value, @"\s+", "");
                if (rawB64.Length > 0) binaries[id] = Convert.FromBase64String(rawB64);
            }
            catch { }
        }

        var titleInfo = doc.Descendants().FirstOrDefault(e => e.Name.LocalName == "title-info");
        var bookTitle = titleInfo?.Elements().FirstOrDefault(e => e.Name.LocalName == "book-title")?.Value?.Trim();
        if (string.IsNullOrWhiteSpace(bookTitle)) bookTitle = Path.GetFileNameWithoutExtension(fileName);

        var authorEl = titleInfo?.Elements().FirstOrDefault(e => e.Name.LocalName == "author");
        var author = authorEl is null
            ? ""
            : string.Join(" ", new[]
            {
                authorEl.Elements().FirstOrDefault(e => e.Name.LocalName == "first-name")?.Value?.Trim(),
                authorEl.Elements().FirstOrDefault(e => e.Name.LocalName == "middle-name")?.Value?.Trim(),
                authorEl.Elements().FirstOrDefault(e => e.Name.LocalName == "last-name")?.Value?.Trim(),
            }.Where(s => !string.IsNullOrWhiteSpace(s)));

        var chapters = new List<EpubChapter>();
        var bodyEl = doc.Descendants().FirstOrDefault(e => e.Name.LocalName == "body");
        if (bodyEl is not null)
        {
            var topSections = bodyEl.Elements().Where(e => e.Name.LocalName == "section").ToArray();
            if (topSections.Length == 0)
            {
                var blocks = ExtractFb2Blocks(bodyEl, binaries);
                if (blocks.Count > 0) chapters.Add(new EpubChapter(bookTitle, blocks));
            }
            else
            {
                foreach (var sec in topSections)
                {
                    var secTitle = sec.Elements().FirstOrDefault(e => e.Name.LocalName == "title")?.Value?.Trim();
                    secTitle = Regex.Replace(secTitle ?? "", @"\s+", " ").Trim();
                    if (string.IsNullOrEmpty(secTitle)) secTitle = $"Section {chapters.Count + 1}";
                    var blocks = ExtractFb2Blocks(sec, binaries);
                    if (blocks.Count == 0) blocks.Add(new EpubBlock(IsHeading: true, secTitle));
                    chapters.Add(new EpubChapter(secTitle, blocks));
                }
            }
        }

        if (chapters.Count == 0)
            chapters.Add(new EpubChapter(bookTitle, [new EpubBlock(IsHeading: false, "Empty FictionBook 2 document.")]));

        return new EpubBook(bookTitle, author, chapters);
    }

    private static List<EpubBlock> ExtractFb2Blocks(XElement container, IReadOnlyDictionary<string, byte[]> binaries)
    {
        var blocks = new List<EpubBlock>();
        foreach (var el in container.Elements())
        {
            var tag = el.Name.LocalName;
            if (tag == "title")
            {
                var text = Regex.Replace(el.Value, @"\s+", " ").Trim();
                if (text.Length > 0) blocks.Add(new EpubBlock(IsHeading: true, text));
            }
            else if (tag == "subtitle")
            {
                var text = Regex.Replace(el.Value, @"\s+", " ").Trim();
                if (text.Length > 0) blocks.Add(new EpubBlock(IsHeading: true, text));
            }
            else if (tag is "p" or "cite" or "v" or "text-author")
            {
                var text = Regex.Replace(el.Value, @"\s+", " ").Trim();
                if (text.Length > 0) blocks.Add(new EpubBlock(IsHeading: false, text));
            }
            else if (tag == "code")
            {
                if (!string.IsNullOrWhiteSpace(el.Value))
                    blocks.Add(new EpubBlock(IsHeading: false, el.Value.TrimEnd(), IsCode: true));
            }
            else if (tag == "image")
            {
                var href = el.Attributes().FirstOrDefault(a => a.Name.LocalName == "href")?.Value?.Trim().TrimStart('#');
                if (!string.IsNullOrEmpty(href) && binaries.TryGetValue(href, out var imgBytes))
                    blocks.Add(new EpubBlock(IsHeading: false, href, imgBytes, href));
            }
            else if (tag is "poem" or "stanza" or "epigraph" or "section")
            {
                blocks.AddRange(ExtractFb2Blocks(el, binaries));
            }
        }
        return blocks;
    }

    internal static void SaveFb2(string path, EpubBook book)
    {
        var full = Path.GetFullPath(path);
        if (FileExclusionFilter.ShouldExclude(full))
            throw new ReaderException("This file path is excluded by Makaw’s privacy rules.");

        XNamespace fbNs = "http://www.gribuser.ru/xml/fictionbook/2.0";
        var parts = (book.Author ?? "").Split(' ', StringSplitOptions.RemoveEmptyEntries);
        var first = parts.Length > 0 ? parts[0] : "Makaw";
        var last = parts.Length > 1 ? string.Join(' ', parts.Skip(1)) : "Author";

        var bodyEl = new XElement(fbNs + "body");
        var chapters = book.Chapters.Count > 0
            ? book.Chapters
            : [new EpubChapter("Section 1", [new EpubBlock(IsHeading: false, "")])];

        foreach (var ch in chapters)
        {
            var secEl = new XElement(fbNs + "section",
                new XElement(fbNs + "title", new XElement(fbNs + "p", ch.Title)));
            var skippedHeading = false;
            foreach (var b in ch.Blocks)
            {
                if (!skippedHeading && b.IsHeading && string.Equals(b.Text.Trim(), ch.Title.Trim(), StringComparison.Ordinal))
                {
                    skippedHeading = true;
                    continue;
                }
                if (b.IsCode)
                    secEl.Add(new XElement(fbNs + "p", new XElement(fbNs + "code", b.Text)));
                else if (b.IsHeading)
                    secEl.Add(new XElement(fbNs + "subtitle", b.Text));
                else if (!string.IsNullOrWhiteSpace(b.Text))
                    secEl.Add(new XElement(fbNs + "p", b.Text));
            }
            bodyEl.Add(secEl);
        }

        var doc = new XDocument(
            new XDeclaration("1.0", "utf-8", null),
            new XElement(fbNs + "FictionBook",
                new XElement(fbNs + "description",
                    new XElement(fbNs + "title-info",
                        new XElement(fbNs + "genre", "prose"),
                        new XElement(fbNs + "author",
                            new XElement(fbNs + "first-name", first),
                            new XElement(fbNs + "last-name", last)),
                        new XElement(fbNs + "book-title", string.IsNullOrWhiteSpace(book.Title) ? Path.GetFileNameWithoutExtension(full) : book.Title),
                        new XElement(fbNs + "lang", "en"))),
                bodyEl));

        var dir = Path.GetDirectoryName(full) ?? ".";
        Directory.CreateDirectory(dir);
        var tmp = Path.Combine(dir, $".tmp-fb2-{Guid.NewGuid():N}");
        File.WriteAllText(tmp, doc.ToString(SaveOptions.None), new UTF8Encoding(false));
        File.Move(tmp, full, overwrite: true);
    }

    // ==================== 3. DRM-FREE PALMDB / MOBI / AZW / TCR READER ====================

    internal static bool TryExtractEmbeddedPdf(Stream stream, out byte[] pdfBytes)
    {
        pdfBytes = [];
        if (stream.Length > MaxPalmFileBytes) return false;
        stream.Position = 0;
        var all = new byte[(int)stream.Length];
        stream.ReadExactly(all);

        var idx = all.AsSpan().IndexOf("%PDF-"u8);
        if (idx < 0) return false;

        var eofIdx = all.AsSpan(idx).LastIndexOf("%%EOF"u8);
        var end = eofIdx >= 0 ? Math.Min(all.Length, idx + eofIdx + 7) : all.Length;
        pdfBytes = all[idx..end];
        return pdfBytes.Length > 32;
    }

    internal static EpubBook ReadPalmOrTcrEbook(string fileName, Stream stream, string ext)
    {
        if (stream.Length > MaxPalmFileBytes)
            throw new ReaderException("E-book exceeds 64 MB safety limit.");

        var normalizedExt = ext.Trim().TrimStart('.').ToLowerInvariant();
        if (normalizedExt == "tcr")
            return ReadTcrBook(fileName, stream);

        stream.Position = 0;
        var raw = new byte[(int)stream.Length];
        stream.ReadExactly(raw);

        if (raw.Length < 80)
            throw new ReaderException("PalmDB header is too short to be a valid e-book.");

        // PalmDB 78-byte header
        var title = ReadNullPaddedAscii(raw.AsSpan(0, 32));
        if (string.IsNullOrWhiteSpace(title)) title = Path.GetFileNameWithoutExtension(fileName);
        var numRecords = BinaryPrimitives.ReadUInt16BigEndian(raw.AsSpan(76, 2));
        if (numRecords == 0 || 78 + numRecords * 8 > raw.Length)
            throw new ReaderException("PalmDB record index is truncated or invalid.");

        var offsets = new int[numRecords];
        for (var i = 0; i < numRecords; i++)
            offsets[i] = checked((int)BinaryPrimitives.ReadUInt32BigEndian(raw.AsSpan(78 + i * 8, 4)));

        ReadOnlySpan<byte> GetRecord(int index)
        {
            var start = offsets[index];
            var end = index + 1 < numRecords ? offsets[index + 1] : raw.Length;
            if (start < 0 || end < start || end > raw.Length)
                throw new ReaderException("PalmDB record offset out of bounds.");
            return raw.AsSpan(start, end - start);
        }

        var rec0 = GetRecord(0);
        if (rec0.Length < 16)
            throw new ReaderException("PalmDOC header (Record 0) is truncated.");

        var compression = BinaryPrimitives.ReadUInt16BigEndian(rec0.Slice(0, 2));
        var recordCount = BinaryPrimitives.ReadUInt16BigEndian(rec0.Slice(8, 2));
        var encryptionType = BinaryPrimitives.ReadUInt16BigEndian(rec0.Slice(12, 2));

        // Fail closed cleanly on DRM encryption — never circumvent DRM.
        if (encryptionType != 0)
            throw new ReaderException($"This e-book is DRM-protected (encryption code {encryptionType}). Makaw only opens DRM-free books.");

        var author = "";
        if (rec0.Length >= 132 && rec0.Slice(16, 4).SequenceEqual("MOBI"u8))
        {
            var fullNameOff = (int)BinaryPrimitives.ReadUInt32BigEndian(rec0.Slice(84, 4));
            var fullNameLen = (int)BinaryPrimitives.ReadUInt32BigEndian(rec0.Slice(88, 4));
            if (fullNameOff > 0 && fullNameLen > 0 && fullNameOff + fullNameLen <= rec0.Length)
            {
                var mobiTitle = Encoding.UTF8.GetString(rec0.Slice(fullNameOff, fullNameLen)).Trim('\0', ' ');
                if (!string.IsNullOrWhiteSpace(mobiTitle)) title = mobiTitle;
            }
        }

        if (compression == 17480)
            throw new ReaderException("This MOBI uses proprietary HUFF/CDIC dictionary compression; only uncompressed and PalmDOC LZ77 DRM-free books are decoded natively.");

        var maxRec = Math.Min((int)recordCount, numRecords - 1);
        using var textMs = new MemoryStream();
        for (var i = 1; i <= maxRec; i++)
        {
            var rec = GetRecord(i);
            if (compression == 1)
            {
                textMs.Write(rec);
            }
            else if (compression == 2)
            {
                var dec = DecompressPalmDocLz77(rec);
                textMs.Write(dec, 0, dec.Length);
            }
            else
            {
                throw new ReaderException($"Unsupported PalmDOC compression mode ({compression}).");
            }
        }

        var decoded = Encoding.UTF8.GetString(textMs.ToArray()).Trim('\0');
        var blocks = HtmlOrPlainToEpubBlocks(decoded);
        if (blocks.Count == 0)
            blocks.Add(new EpubBlock(IsHeading: false, "No readable text records were found in this PalmDB file."));

        return new EpubBook(title, author, [new EpubChapter(title, blocks)]);
    }

    private static byte[] DecompressPalmDocLz77(ReadOnlySpan<byte> src)
    {
        var outBuf = new List<byte>(src.Length * 2);
        var i = 0;
        while (i < src.Length)
        {
            var b = src[i++];
            if (b == 0)
            {
                outBuf.Add(0);
            }
            else if (b <= 8)
            {
                for (var j = 0; j < b && i < src.Length; j++)
                    outBuf.Add(src[i++]);
            }
            else if (b <= 0x7F)
            {
                outBuf.Add(b);
            }
            else if (b <= 0xBF)
            {
                if (i >= src.Length) break;
                var b2 = src[i++];
                var combined = (b << 8) | b2;
                var dist = (combined >> 3) & 0x07FF;
                var length = (combined & 0x07) + 3;
                if (dist <= 0 || dist > outBuf.Count) continue;
                for (var k = 0; k < length; k++)
                    outBuf.Add(outBuf[outBuf.Count - dist]);
            }
            else
            {
                outBuf.Add((byte)' ');
                outBuf.Add((byte)(b ^ 0x80));
            }
        }
        return [.. outBuf];
    }

    private static EpubBook ReadTcrBook(string fileName, Stream stream)
    {
        stream.Position = 0;
        var data = new byte[(int)stream.Length];
        stream.ReadExactly(data);

        const string sig = "!!8-Bit!!";
        if (data.Length < sig.Length + 256 || Encoding.ASCII.GetString(data, 0, sig.Length) != sig)
            throw new ReaderException("Invalid TCR file header (expected !!8-Bit!! signature).");

        var pos = sig.Length;
        var dict = new string[256];
        for (var code = 0; code < 256; code++)
        {
            if (pos >= data.Length) throw new ReaderException("Truncated TCR dictionary table.");
            var len = data[pos++];
            if (pos + len > data.Length) throw new ReaderException("Truncated TCR dictionary entry.");
            dict[code] = Encoding.UTF8.GetString(data, pos, len);
            pos += len;
        }

        var sb = new StringBuilder((data.Length - pos) * 2);
        for (var i = pos; i < data.Length; i++)
            sb.Append(dict[data[i]]);

        var title = Path.GetFileNameWithoutExtension(fileName);
        var blocks = HtmlOrPlainToEpubBlocks(sb.ToString());
        if (blocks.Count == 0) blocks.Add(new EpubBlock(IsHeading: false, ""));
        return new EpubBook(title, "", [new EpubChapter(title, blocks)]);
    }

    private static List<EpubBlock> HtmlOrPlainToEpubBlocks(string raw)
    {
        var blocks = new List<EpubBlock>();
        if (string.IsNullOrWhiteSpace(raw)) return blocks;

        var looksHtml = raw.Contains("<html", StringComparison.OrdinalIgnoreCase) ||
                        raw.Contains("<p", StringComparison.OrdinalIgnoreCase) ||
                        raw.Contains("<mbp:", StringComparison.OrdinalIgnoreCase);
        if (looksHtml)
        {
            var cleaned = Regex.Replace(raw, @"<(script|style)[^>]*>[\s\S]*?</\1>", " ", RegexOptions.IgnoreCase);
            foreach (Match m in Regex.Matches(cleaned, @"<(h[1-6]|p|blockquote|div)[^>]*>([\s\S]*?)</\1>", RegexOptions.IgnoreCase))
            {
                var tag = m.Groups[1].Value.ToLowerInvariant();
                var text = WebUtility.HtmlDecode(Regex.Replace(m.Groups[2].Value, "<[^>]+>", " "));
                text = Regex.Replace(text, @"\s+", " ").Trim();
                if (text.Length > 0) blocks.Add(new EpubBlock(tag.StartsWith('h'), text));
            }
            if (blocks.Count > 0) return blocks;
            raw = WebUtility.HtmlDecode(Regex.Replace(cleaned, "<[^>]+>", "\n"));
        }

        foreach (var para in raw.Split(["\r\n\r\n", "\n\n", "\r\n", "\n"], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
        {
            if (!string.IsNullOrWhiteSpace(para))
                blocks.Add(new EpubBlock(IsHeading: false, para));
        }
        return blocks;
    }

    // ==================== 4. CBT / CBZ COMIC PACKER & CBR/CB7/CBA INSPECTOR ====================

    internal static IReadOnlyList<string> ListCbtPages(string cbtPath)
    {
        var full = Path.GetFullPath(cbtPath);
        if (FileExclusionFilter.ShouldExclude(full))
            throw new ReaderException("This comic archive is excluded by Makaw’s privacy rules.");

        var pages = new List<string>();
        using var fs = new FileStream(full, FileMode.Open, FileAccess.Read, FileShare.Read);
        using var reader = new TarReader(fs);
        while (reader.GetNextEntry() is { } entry)
        {
            if (entry.EntryType is TarEntryType.Directory) continue;
            var name = entry.Name.Replace('\\', '/');
            if (!FileExclusionFilter.ShouldExclude(name) &&
                ImageExts.Contains(Path.GetExtension(name), StringComparer.OrdinalIgnoreCase))
            {
                pages.Add(name);
            }
        }
        return pages.OrderBy(p => p, NaturalSortComparer.Instance).ToArray();
    }

    internal static byte[] ReadCbtPageBytes(string cbtPath, string entryName)
    {
        var full = Path.GetFullPath(cbtPath);
        using var fs = new FileStream(full, FileMode.Open, FileAccess.Read, FileShare.Read);
        using var reader = new TarReader(fs);
        while (reader.GetNextEntry() is { } entry)
        {
            if (entry.Name.Replace('\\', '/').Equals(entryName, StringComparison.OrdinalIgnoreCase))
            {
                if (entry.Length > MaxComicPageBytes)
                    throw new ReaderException("Comic page exceeds 24 MB safety limit.");
                using var ms = new MemoryStream();
                entry.DataStream?.CopyTo(ms);
                return ms.ToArray();
            }
        }
        throw new ReaderException($"Page not found inside CBT archive: {entryName}");
    }

    internal static void PackImagesToCbt(string outputPath, IReadOnlyList<(string Name, byte[] Data)> pages)
    {
        var full = Path.GetFullPath(outputPath);
        if (FileExclusionFilter.ShouldExclude(full))
            throw new ReaderException("This output path is excluded by Makaw’s privacy rules.");

        var dir = Path.GetDirectoryName(full) ?? ".";
        Directory.CreateDirectory(dir);
        var tmp = Path.Combine(dir, $".tmp-cbt-{Guid.NewGuid():N}");
        try
        {
            using (var fs = new FileStream(tmp, FileMode.Create, FileAccess.ReadWrite, FileShare.None))
            using (var writer = new TarWriter(fs, TarEntryFormat.Pax, leaveOpen: false))
            {
                foreach (var (name, data) in pages)
                {
                    var cleanName = Path.GetFileName(name);
                    var entry = new PaxTarEntry(TarEntryType.RegularFile, cleanName)
                    {
                        DataStream = new MemoryStream(data, writable: false),
                    };
                    writer.WriteEntry(entry);
                }
            }
            File.Move(tmp, full, overwrite: true);
        }
        catch
        {
            try { if (File.Exists(tmp)) File.Delete(tmp); } catch { }
            throw;
        }
    }

    internal static void PackImagesToCbz(string outputPath, IReadOnlyList<(string Name, byte[] Data)> pages)
    {
        var full = Path.GetFullPath(outputPath);
        if (FileExclusionFilter.ShouldExclude(full))
            throw new ReaderException("This output path is excluded by Makaw’s privacy rules.");

        var dir = Path.GetDirectoryName(full) ?? ".";
        Directory.CreateDirectory(dir);
        var tmp = Path.Combine(dir, $".tmp-cbz-{Guid.NewGuid():N}");
        try
        {
            using (var fs = new FileStream(tmp, FileMode.Create, FileAccess.ReadWrite, FileShare.None))
            using (var zip = new ZipArchive(fs, ZipArchiveMode.Create, leaveOpen: false))
            {
                foreach (var (name, data) in pages)
                {
                    var entry = zip.CreateEntry(Path.GetFileName(name), CompressionLevel.Optimal);
                    using var dst = entry.Open();
                    dst.Write(data, 0, data.Length);
                }
            }
            File.Move(tmp, full, overwrite: true);
        }
        catch
        {
            try { if (File.Exists(tmp)) File.Delete(tmp); } catch { }
            throw;
        }
    }

    internal static LegacyComicInspection InspectLegacyComic(string path)
    {
        var full = Path.GetFullPath(path);
        var ext = Path.GetExtension(full).ToLowerInvariant();
        var header = new byte[Math.Min(64, (int)new FileInfo(full).Length)];
        using (var fs = new FileStream(full, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
            fs.ReadExactly(header);

        // Many comics saved as .cbr/.cb7 are actually ZIP containers renamed by users.
        if (header.Length >= 4 && header[0] == 'P' && header[1] == 'K' && header[2] == 3 && header[3] == 4)
        {
            var zipPages = CbzComicArchive.ListPages(full);
            return new LegacyComicInspection("ZIP-Backed Comic Archive", "PK\\x03\\x04 (ZIP)", zipPages, true,
                $"Misnamed ZIP archive ({zipPages.Count} image pages) — Makaw renders pages directly.");
        }

        if (header.Length >= 8 && header.AsSpan(0, 8).SequenceEqual("Rar!\x1A\x07\x01\x00"u8))
            return new LegacyComicInspection("RAR5 Comic Book (.cbr)", "Rar! (RAR5)", [], false,
                "Valid RAR5 container detected. Compressed RAR5 decoding bridges through external 7-Zip/UnRAR in Makaw 3.12.0.");

        if (header.Length >= 7 && header.AsSpan(0, 7).SequenceEqual("Rar!\x1A\x07\x00"u8))
            return new LegacyComicInspection("RAR4 Comic Book (.cbr)", "Rar! (RAR4)", [], false,
                "Valid RAR4 container detected. Compressed RAR4 decoding bridges through external 7-Zip/UnRAR in Makaw 3.12.0.");

        if (header.Length >= 6 && header.AsSpan(0, 6).SequenceEqual("7z\xBC\xAF\x27\x1C"u8))
            return new LegacyComicInspection("7-Zip Comic Book (.cb7)", "7z (LZMA)", [], false,
                "Valid 7z container detected. Native LZMA2 / 7z bridge completes in Makaw 3.12.0.");

        if (header.Length >= 14 && header.AsSpan(7, 7).SequenceEqual("**ACE**"u8))
            return new LegacyComicInspection("ACE Comic Book (.cba)", "**ACE**", [], false,
                "Valid ACE archive detected. Legacy ACE extraction is surfaced as inspect-only for security.");

        return new LegacyComicInspection($"Comic Archive ({ext.ToUpperInvariant()})", "Custom/Binary", [], false,
            "Unrecognized binary comic container header; convert to .cbz or .cbt for full page rendering.");
    }

    private static string ReadNullPaddedAscii(ReadOnlySpan<byte> bytes)
    {
        var end = bytes.IndexOf((byte)0);
        var slice = end >= 0 ? bytes[..end] : bytes;
        return Encoding.UTF8.GetString(slice).Trim();
    }

    private static void WriteZipText(ZipArchive zip, string entryPath, string text)
    {
        var entry = zip.CreateEntry(entryPath, CompressionLevel.Optimal);
        using var sw = new StreamWriter(entry.Open(), new UTF8Encoding(false));
        sw.Write(text);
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
