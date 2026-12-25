using System.IO.Compression;
using System.Net;
using System.Text.RegularExpressions;
using System.Xml;
using System.Xml.Linq;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

internal sealed record EpubBlock(
    bool IsHeading,
    string Text,
    byte[]? ImageBytes = null,
    string? ImageAlt = null,
    bool IsCode = false);

internal sealed record EpubChapter(string Title, IReadOnlyList<EpubBlock> Blocks);

internal sealed record EpubBook(string Title, string Author, IReadOnlyList<EpubChapter> Chapters);

internal static class EpubBookReader
{
    private const int MaxEntryBytes = 8 * 1024 * 1024;
    private const int MaxImageBytes = 4 * 1024 * 1024;
    private const int MaxChapters = 180;

    private static readonly XNamespace ContainerNs = "urn:oasis:names:tc:opendocument:xmlns:container";
    private static readonly XNamespace DcNs = "http://purl.org/dc/elements/1.1/";
    private static readonly XNamespace XlinkNs = "http://www.w3.org/1999/xlink";

    internal static EpubBook Read(string fileName, Stream source, CancellationToken token = default)
    {
        token.ThrowIfCancellationRequested();
        if (FileExclusionFilter.ShouldExclude(fileName))
            throw new ReaderException("This file is excluded by Makaw’s privacy rules.");

        try
        {
            using var archive = new ZipArchive(source, ZipArchiveMode.Read, leaveOpen: true);
            var containerEntry = archive.GetEntry("META-INF/container.xml")
                ?? throw new ReaderException("EPUB container metadata missing.");
            var containerDoc = ReadXml(containerEntry, token);

            var opfPath = containerDoc
                .Descendants(ContainerNs + "rootfile")
                .Select(e => e.Attribute("full-path")?.Value)
                .FirstOrDefault(v => !string.IsNullOrWhiteSpace(v))
                ?? containerDoc.Descendants().FirstOrDefault(e => e.Name.LocalName == "rootfile")?.Attribute("full-path")?.Value
                ?? throw new ReaderException("EPUB package document path missing.");

            var normalizedOpf = NormalizeEntryPath(opfPath);
            var opfEntry = archive.GetEntry(normalizedOpf)
                ?? throw new ReaderException("EPUB OPF package document could not be opened.");
            var opfDir = Path.GetDirectoryName(normalizedOpf)?.Replace('\\', '/') ?? "";
            var opfDoc = ReadXml(opfEntry, token);
            var opfNs = opfDoc.Root?.Name.Namespace ?? XNamespace.None;

            var title = opfDoc.Descendants(DcNs + "title").FirstOrDefault()?.Value?.Trim();
            if (string.IsNullOrEmpty(title))
                title = Path.GetFileNameWithoutExtension(fileName);

            var author = opfDoc.Descendants(DcNs + "creator").FirstOrDefault()?.Value?.Trim() ?? "";

            var manifest = new Dictionary<string, (string Href, string MediaType)>(StringComparer.Ordinal);
            foreach (var item in opfDoc.Descendants(opfNs + "item"))
            {
                token.ThrowIfCancellationRequested();
                var id = item.Attribute("id")?.Value;
                var href = item.Attribute("href")?.Value;
                var mediaType = item.Attribute("media-type")?.Value ?? "";
                if (!string.IsNullOrEmpty(id) && !string.IsNullOrEmpty(href))
                    manifest[id] = (Uri.UnescapeDataString(href), mediaType);
            }

            var chapters = new List<EpubChapter>();
            foreach (var itemref in opfDoc.Descendants(opfNs + "itemref").Take(MaxChapters))
            {
                token.ThrowIfCancellationRequested();
                var idref = itemref.Attribute("idref")?.Value;
                if (string.IsNullOrEmpty(idref) || !manifest.TryGetValue(idref, out var item)) continue;
                var entryPath = CombineZipPath(opfDir, item.Href);
                var chapterEntry = FindZipEntry(archive, entryPath);
                if (chapterEntry is null) continue;

                var chapterDir = Path.GetDirectoryName(entryPath)?.Replace('\\', '/') ?? "";
                var chapter = ParseChapter(archive, chapterDir, chapterEntry, chapters.Count + 1, token);
                if (chapter.Blocks.Count > 0) chapters.Add(chapter);
            }

            if (chapters.Count == 0)
                throw new ReaderException("No readable chapters were found in this EPUB book.");

            return new EpubBook(title, author, chapters);
        }
        catch (Exception ex) when (ex is InvalidDataException or XmlException or IOException)
        {
            throw new ReaderException("Makaw couldn’t open this EPUB file cleanly. The archive may be corrupted or DRM-protected.");
        }
    }

    private static EpubChapter ParseChapter(ZipArchive archive, string chapterDir, ZipArchiveEntry entry, int fallbackIndex, CancellationToken token)
    {
        var raw = ReadText(entry, token);
        var blocks = new List<EpubBlock>();
        string? chapterTitle = null;
        var imageCount = 0;

        try
        {
            var doc = XDocument.Parse(raw, LoadOptions.None);
            doc.Descendants().Where(e => e.Name.LocalName is "script" or "style").Remove();
            var body = doc.Descendants().FirstOrDefault(e => e.Name.LocalName == "body") ?? doc.Root;
            if (body is not null)
            {
                foreach (var el in body.Descendants())
                {
                    token.ThrowIfCancellationRequested();
                    var tag = el.Name.LocalName.ToLowerInvariant();
                    if (tag is "h1" or "h2" or "h3" or "h4" or "h5" or "h6")
                    {
                        var text = CleanWhitespace(el.Value);
                        if (text.Length == 0) continue;
                        chapterTitle ??= text;
                        blocks.Add(new EpubBlock(IsHeading: true, text));
                    }
                    else if (tag == "pre")
                    {
                        var codeText = WebUtility.HtmlDecode(el.Value).TrimEnd();
                        if (codeText.Length > 0) blocks.Add(new EpubBlock(IsHeading: false, codeText, IsCode: true));
                    }
                    else if ((tag == "img" || tag == "image") && imageCount < 30)
                    {
                        var src = el.Attribute("src")?.Value
                                  ?? el.Attribute("href")?.Value
                                  ?? el.Attribute(XlinkNs + "href")?.Value;
                        if (!string.IsNullOrWhiteSpace(src))
                        {
                            var imgPath = CombineZipPath(chapterDir, Uri.UnescapeDataString(src));
                            var imgEntry = FindZipEntry(archive, imgPath);
                            var ext = Path.GetExtension(imgPath).ToLowerInvariant();
                            if (imgEntry is not null && imgEntry.Length > 0 && imgEntry.Length <= MaxImageBytes &&
                                ext is ".png" or ".jpg" or ".jpeg" or ".gif" or ".bmp" or ".webp")
                            {
                                using var imgMs = ReadBounded(imgEntry, MaxImageBytes, token);
                                var alt = el.Attribute("alt")?.Value?.Trim() ?? "";
                                blocks.Add(new EpubBlock(IsHeading: false, alt, imgMs.ToArray(), alt));
                                imageCount++;
                            }
                        }
                    }
                    else if (tag is "p" or "li" or "blockquote")
                    {
                        if (el.Ancestors().Any(a => a.Name.LocalName.ToLowerInvariant() is "p" or "li" or "blockquote" or "pre" or "h1" or "h2" or "h3" or "h4" or "h5" or "h6"))
                            continue;
                        var text = CleanWhitespace(el.Value);
                        if (text.Length > 0) blocks.Add(new EpubBlock(IsHeading: false, tag == "li" ? $"• {text}" : text));
                    }
                }

                if (blocks.Count == 0)
                {
                    var fallback = CleanWhitespace(body.Value);
                    if (fallback.Length > 0) blocks.Add(new EpubBlock(IsHeading: false, fallback));
                }
            }

            if (string.IsNullOrEmpty(chapterTitle))
            {
                var htmlTitle = doc.Descendants().FirstOrDefault(e => e.Name.LocalName.Equals("title", StringComparison.OrdinalIgnoreCase))?.Value;
                if (!string.IsNullOrWhiteSpace(htmlTitle)) chapterTitle = CleanWhitespace(htmlTitle);
            }
        }
        catch (XmlException)
        {
            var noScripts = Regex.Replace(raw, @"<(script|style)[^>]*>[\s\S]*?</\1>", " ", RegexOptions.IgnoreCase);
            var stripped = CleanWhitespace(WebUtility.HtmlDecode(Regex.Replace(noScripts, "<[^>]+>", "\n")));
            foreach (var para in stripped.Split('\n', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
            {
                blocks.Add(new EpubBlock(IsHeading: false, para));
            }
        }

        return new EpubChapter(chapterTitle ?? $"Chapter {fallbackIndex}", blocks);
    }

    private static ZipArchiveEntry? FindZipEntry(ZipArchive archive, string path) =>
        archive.GetEntry(path) ?? archive.Entries.FirstOrDefault(e => e.FullName.Equals(path, StringComparison.OrdinalIgnoreCase));

    private static string CleanWhitespace(string input) =>
        Regex.Replace(input, @"\s+", " ").Trim();

    private static string CombineZipPath(string baseDir, string relHref)
    {
        var hash = relHref.IndexOf('#');
        if (hash >= 0) relHref = relHref[..hash];
        var combined = string.IsNullOrEmpty(baseDir) ? relHref : $"{baseDir}/{relHref}";
        var parts = new List<string>();
        foreach (var part in combined.Replace('\\', '/').Split('/', StringSplitOptions.RemoveEmptyEntries))
        {
            if (part == ".") continue;
            if (part == ".." && parts.Count > 0) parts.RemoveAt(parts.Count - 1);
            else if (part != "..") parts.Add(part);
        }
        return string.Join('/', parts);
    }

    private static string NormalizeEntryPath(string path) => path.Replace('\\', '/').TrimStart('/');

    private static XDocument ReadXml(ZipArchiveEntry entry, CancellationToken token)
    {
        using var ms = ReadBounded(entry, MaxEntryBytes, token);
        return XDocument.Load(ms, LoadOptions.None);
    }

    private static string ReadText(ZipArchiveEntry entry, CancellationToken token)
    {
        using var ms = ReadBounded(entry, MaxEntryBytes, token);
        using var reader = new StreamReader(ms, detectEncodingFromByteOrderMarks: true);
        return reader.ReadToEnd();
    }

    private static MemoryStream ReadBounded(ZipArchiveEntry entry, int limit, CancellationToken token)
    {
        if (entry.Length > limit)
            throw new ReaderException($"EPUB entry exceeds {limit / (1024 * 1024)} MB safety limit.");

        using var stream = entry.Open();
        var ms = new MemoryStream();
        var buf = new byte[16 * 1024];
        var total = 0;
        while (true)
        {
            token.ThrowIfCancellationRequested();
            var read = stream.Read(buf, 0, buf.Length);
            if (read == 0) break;
            total += read;
            if (total > limit)
            {
                ms.Dispose();
                throw new ReaderException($"EPUB entry exceeds {limit / (1024 * 1024)} MB safety limit.");
            }
            ms.Write(buf, 0, read);
        }
        ms.Position = 0;
        return ms;
    }
}
