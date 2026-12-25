using System.Globalization;
using System.IO.Compression;
using System.Text;
using System.Text.RegularExpressions;
using System.Xml;
using System.Xml.Linq;
using Makaw.Desktop.Domain;
using UglyToad.PdfPig.Content;
using UglyToad.PdfPig.Writer;
using PdfPigDocument = UglyToad.PdfPig.PdfDocument;

namespace Makaw.Desktop.Platform;

// ---------- 1. PDF Page Organizer & Merger (WD-PARITY-PDFORG) ----------

internal sealed record PdfOrganizerPage(
    string SourcePath,
    string SourceName,
    int SourcePageNumber,
    int ExtraRotationDegrees)
{
    public string DisplayLabel => ExtraRotationDegrees == 0
        ? $"{SourceName} · Page {SourcePageNumber}"
        : $"{SourceName} · Page {SourcePageNumber} (+{ExtraRotationDegrees}°)";
}

internal static class PdfOrganizerService
{
    internal static IReadOnlyList<PdfOrganizerPage> LoadPages(string pdfPath)
    {
        if (string.IsNullOrWhiteSpace(pdfPath))
            throw new ReaderException("Choose a PDF file to add.");
        var full = Path.GetFullPath(pdfPath);
        if (FileExclusionFilter.ShouldExclude(full))
            throw new ReaderException("This file is excluded by Makaw's privacy rules.");
        if (!File.Exists(full))
            throw new FileNotFoundException("PDF file not found.", full);

        using var doc = PdfPigDocument.Open(full);
        var name = Path.GetFileName(full);
        var pages = new List<PdfOrganizerPage>(doc.NumberOfPages);
        for (var p = 1; p <= doc.NumberOfPages; p++)
        {
            pages.Add(new PdfOrganizerPage(full, name, p, 0));
        }
        return pages;
    }

    internal static void BuildOrganizedPdf(IReadOnlyList<PdfOrganizerPage> pages, string outputPath)
    {
        if (pages is null || pages.Count == 0)
            throw new ReaderException("Select at least one page before saving an organized PDF.");
        if (string.IsNullOrWhiteSpace(outputPath))
            throw new ReaderException("Choose an output file path for the organized PDF.");

        var fullOut = Path.GetFullPath(outputPath);
        if (FileExclusionFilter.ShouldExclude(fullOut))
            throw new ReaderException("Target filename is excluded by Makaw's privacy rules.");

        var outDir = Path.GetDirectoryName(fullOut) ?? throw new ReaderException("Invalid output folder.");
        Directory.CreateDirectory(outDir);
        var tempPath = Path.Combine(outDir, $".makaw-pdforg-{Guid.NewGuid():N}.tmp");

        var openedDocs = new Dictionary<string, PdfPigDocument>(StringComparer.OrdinalIgnoreCase);
        try
        {
            using var builder = new PdfDocumentBuilder();
            builder.DocumentInformation.Producer = "Makaw PDF Organizer";

            foreach (var item in pages)
            {
                var srcFull = Path.GetFullPath(item.SourcePath);
                if (FileExclusionFilter.ShouldExclude(srcFull))
                    throw new ReaderException($"Excluded file cannot be included: {Path.GetFileName(srcFull)}");

                if (!openedDocs.TryGetValue(srcFull, out var srcDoc))
                {
                    srcDoc = PdfPigDocument.Open(srcFull);
                    openedDocs[srcFull] = srcDoc;
                }

                if (item.SourcePageNumber < 1 || item.SourcePageNumber > srcDoc.NumberOfPages)
                    throw new ReaderException($"Page {item.SourcePageNumber} is out of range for {item.SourceName}.");

                var srcPage = srcDoc.GetPage(item.SourcePageNumber);
                var rawDegrees = srcPage.Rotation.Value + item.ExtraRotationDegrees;
                var mod = ((rawDegrees % 360) + 360) % 360;
                var snapped = ((mod + 45) / 90 * 90) % 360;

                var addedPage = builder.AddPage(srcDoc, item.SourcePageNumber);
                addedPage.SetRotation(new PageRotationDegrees(snapped));
            }

            var bytes = builder.Build();
            File.WriteAllBytes(tempPath, bytes);
            File.Move(tempPath, fullOut, overwrite: true);
        }
        finally
        {
            foreach (var doc in openedDocs.Values)
            {
                try { doc.Dispose(); } catch { }
            }
            try { if (File.Exists(tempPath)) File.Delete(tempPath); } catch { }
        }
    }
}

// ---------- 2. Read-Aloud Narration Chunker (WD-PARITY-LISTEN) ----------

internal sealed record NarrationChunk(int Index, string Text);

internal static partial class NarrationChunker
{
    internal static IReadOnlyList<NarrationChunk> ChunkText(string? text, int maxCharsPerChunk = 280)
    {
        if (string.IsNullOrWhiteSpace(text)) return [];
        maxCharsPerChunk = Math.Clamp(maxCharsPerChunk, 80, 1000);

        var cleaned = CleanForSpeech(text);
        if (string.IsNullOrWhiteSpace(cleaned)) return [];

        var chunks = new List<NarrationChunk>();
        var current = new StringBuilder();

        void Flush()
        {
            var s = current.ToString().Trim();
            current.Clear();
            if (s.Length > 0) chunks.Add(new NarrationChunk(chunks.Count, s));
        }

        var paragraphs = cleaned.Split(["\r\n", "\n"], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
        foreach (var para in paragraphs)
        {
            var sentences = SentenceSplitRegex().Split(para);
            foreach (var rawSentence in sentences)
            {
                var sentence = rawSentence.Trim();
                if (sentence.Length == 0) continue;

                if (sentence.Length > maxCharsPerChunk)
                {
                    if (current.Length > 0) Flush();
                    AppendWordWrapped(sentence, maxCharsPerChunk, piece => chunks.Add(new NarrationChunk(chunks.Count, piece)));
                    continue;
                }

                if (current.Length > 0 && current.Length + 1 + sentence.Length > maxCharsPerChunk)
                {
                    Flush();
                }

                if (current.Length > 0) current.Append(' ');
                current.Append(sentence);
            }

            if (current.Length > 0) Flush();
        }

        return chunks;
    }

    private static string CleanForSpeech(string raw)
    {
        var s = MarkdownLinkRegex().Replace(raw, "$1");
        s = HeadingPrefixRegex().Replace(s, "");
        s = InlineMarkupRegex().Replace(s, " ");
        s = MultiSpaceRegex().Replace(s, " ");
        return s.Trim();
    }

    private static void AppendWordWrapped(string sentence, int maxLen, Action<string> emit)
    {
        var words = sentence.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        var line = new StringBuilder();
        foreach (var word in words)
        {
            if (word.Length > maxLen)
            {
                if (line.Length > 0) { emit(line.ToString().Trim()); line.Clear(); }
                for (var i = 0; i < word.Length; i += maxLen)
                {
                    emit(word.Substring(i, Math.Min(maxLen, word.Length - i)));
                }
                continue;
            }
            if (line.Length > 0 && line.Length + 1 + word.Length > maxLen)
            {
                emit(line.ToString().Trim());
                line.Clear();
            }
            if (line.Length > 0) line.Append(' ');
            line.Append(word);
        }
        if (line.Length > 0) emit(line.ToString().Trim());
    }

    [GeneratedRegex(@"\[([^\]]+)\]\([^)]+\)")]
    private static partial Regex MarkdownLinkRegex();

    [GeneratedRegex(@"(?m)^\s*(?:#{1,6}\s+|[-*+]\s+|\d+\.\s+|>\s+)")]
    private static partial Regex HeadingPrefixRegex();

    [GeneratedRegex(@"[`*_~]+")]
    private static partial Regex InlineMarkupRegex();

    [GeneratedRegex(@"[ \t]{2,}")]
    private static partial Regex MultiSpaceRegex();

    [GeneratedRegex(@"(?<=[.!?])\s+")]
    private static partial Regex SentenceSplitRegex();
}

// ---------- 3. ZIP Archive Viewer & Safe Extractor/Compressor (WD-PARITY-ARCHIVE) ----------

internal sealed record ArchiveEntryInfo(
    string FullName,
    string Name,
    bool IsDirectory,
    long CompressedSize,
    long UncompressedSize,
    DateTimeOffset LastModified,
    bool IsExcluded)
{
    public string SizeLabel => IsDirectory ? "DIR" : FormatSize(UncompressedSize);
    public string StatusBadge => IsExcluded ? "EXCLUDED" : IsDirectory ? "FOLDER" : "FILE";

    private static string FormatSize(long bytes) => bytes switch
    {
        < 1024 => $"{bytes} B",
        < 1024 * 1024 => $"{bytes / 1024.0:0.0} KB",
        < 1024L * 1024 * 1024 => $"{bytes / (1024.0 * 1024.0):0.0} MB",
        _ => $"{bytes / (1024.0 * 1024.0 * 1024.0):0.00} GB",
    };
}

internal sealed record ArchiveInspection(
    string ArchivePath,
    IReadOnlyList<ArchiveEntryInfo> Entries,
    int TotalFiles,
    int ExcludedCount,
    long TotalUncompressedBytes,
    bool Truncated);

internal static class ZipArchiveService
{
    private const long MaxSingleEntryBytes = 256L * 1024 * 1024;
    private const long MaxTotalExtractBytes = 512L * 1024 * 1024;

    internal static ArchiveInspection InspectZip(string zipPath, int maxEntries = 2000)
    {
        var full = Path.GetFullPath(zipPath);
        if (FileExclusionFilter.ShouldExclude(full))
            throw new ReaderException("This archive is excluded by Makaw's privacy rules.");

        using var fs = new FileStream(full, FileMode.Open, FileAccess.Read, FileShare.Read);
        using var archive = new ZipArchive(fs, ZipArchiveMode.Read, leaveOpen: false);

        var list = new List<ArchiveEntryInfo>();
        var totalFiles = 0;
        var excluded = 0;
        long totalBytes = 0;
        var truncated = false;

        foreach (var entry in archive.Entries)
        {
            if (list.Count >= maxEntries)
            {
                truncated = true;
                break;
            }
            var normalized = entry.FullName.Replace('\\', '/');
            var isDir = normalized.EndsWith('/') || string.IsNullOrEmpty(entry.Name);
            var isExcluded = IsEntryPrivacyExcluded(normalized);
            if (!isDir)
            {
                totalFiles++;
                totalBytes += Math.Max(0, entry.Length);
                if (isExcluded) excluded++;
            }
            var displayName = string.IsNullOrEmpty(entry.Name)
                ? normalized.TrimEnd('/')
                : entry.Name;
            list.Add(new ArchiveEntryInfo(
                normalized,
                displayName,
                isDir,
                Math.Max(0, entry.CompressedLength),
                Math.Max(0, entry.Length),
                entry.LastWriteTime,
                isExcluded));
        }

        var sorted = list
            .OrderByDescending(e => e.IsDirectory)
            .ThenBy(e => e.FullName, NaturalSortComparer.Instance)
            .ToArray();

        return new ArchiveInspection(full, sorted, totalFiles, excluded, totalBytes, truncated);
    }

    internal static (int ExtractedFiles, int SkippedExcluded, int SkippedUnsafe) ExtractZip(
        string zipPath,
        string destinationFolder,
        CancellationToken ct = default)
    {
        var fullZip = Path.GetFullPath(zipPath);
        if (FileExclusionFilter.ShouldExclude(fullZip))
            throw new ReaderException("This archive is excluded by Makaw's privacy rules.");

        var destRoot = Path.GetFullPath(destinationFolder);
        Directory.CreateDirectory(destRoot);
        var destRootWithSep = destRoot.EndsWith(Path.DirectorySeparatorChar)
            ? destRoot
            : destRoot + Path.DirectorySeparatorChar;

        using var fs = new FileStream(fullZip, FileMode.Open, FileAccess.Read, FileShare.Read);
        using var archive = new ZipArchive(fs, ZipArchiveMode.Read, leaveOpen: false);

        var extracted = 0;
        var skippedExcluded = 0;
        var skippedUnsafe = 0;
        long totalWritten = 0;
        var buffer = new byte[64 * 1024];

        foreach (var entry in archive.Entries)
        {
            ct.ThrowIfCancellationRequested();
            var normalized = entry.FullName.Replace('\\', '/');
            var relOs = normalized.Replace('/', Path.DirectorySeparatorChar).TrimStart(Path.DirectorySeparatorChar);
            if (string.IsNullOrWhiteSpace(relOs)) continue;

            if (Path.IsPathRooted(relOs) || ContainsDotDotSegment(normalized))
            {
                skippedUnsafe++;
                continue;
            }

            string targetPath;
            try
            {
                targetPath = Path.GetFullPath(Path.Combine(destRoot, relOs));
            }
            catch (Exception ex) when (ex is ArgumentException or NotSupportedException or PathTooLongException)
            {
                skippedUnsafe++;
                continue;
            }

            if (!targetPath.StartsWith(destRootWithSep, StringComparison.OrdinalIgnoreCase)
                && !string.Equals(targetPath, destRoot, StringComparison.OrdinalIgnoreCase))
            {
                skippedUnsafe++;
                continue;
            }

            var isDir = normalized.EndsWith('/') || string.IsNullOrEmpty(entry.Name);
            if (IsEntryPrivacyExcluded(normalized))
            {
                if (!isDir) skippedExcluded++;
                continue;
            }

            if (isDir)
            {
                Directory.CreateDirectory(targetPath);
                continue;
            }

            if (entry.Length > MaxSingleEntryBytes || totalWritten + Math.Max(0, entry.Length) > MaxTotalExtractBytes)
            {
                skippedUnsafe++;
                continue;
            }

            var parentDir = Path.GetDirectoryName(targetPath);
            if (!string.IsNullOrEmpty(parentDir)) Directory.CreateDirectory(parentDir);

            using var src = entry.Open();
            using var dst = new FileStream(targetPath, FileMode.Create, FileAccess.Write, FileShare.None);
            long entryWritten = 0;
            while (true)
            {
                ct.ThrowIfCancellationRequested();
                var read = src.Read(buffer, 0, buffer.Length);
                if (read == 0) break;
                entryWritten += read;
                totalWritten += read;
                if (entryWritten > MaxSingleEntryBytes || totalWritten > MaxTotalExtractBytes)
                {
                    dst.Dispose();
                    try { File.Delete(targetPath); } catch { }
                    throw new ReaderException("Archive extraction exceeded Makaw's 512 MB safety cap.");
                }
                dst.Write(buffer, 0, read);
            }
            extracted++;
        }

        return (extracted, skippedExcluded, skippedUnsafe);
    }

    internal static (int AddedFiles, int SkippedExcluded) CompressToZip(
        IReadOnlyList<string> sourcePaths,
        string destinationZipPath,
        CancellationToken ct = default)
    {
        if (sourcePaths is null || sourcePaths.Count == 0)
            throw new ReaderException("Select one or more files or folders to compress.");

        var fullDest = Path.GetFullPath(destinationZipPath);
        if (FileExclusionFilter.ShouldExclude(fullDest))
            throw new ReaderException("Destination archive name is excluded by Makaw's privacy rules.");

        var destDir = Path.GetDirectoryName(fullDest) ?? throw new ReaderException("Invalid destination folder.");
        Directory.CreateDirectory(destDir);
        var tempZip = Path.Combine(destDir, $".makaw-zip-{Guid.NewGuid():N}.tmp");

        var added = 0;
        var skipped = 0;
        var seenEntries = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        try
        {
            using (var fs = new FileStream(tempZip, FileMode.Create, FileAccess.Write, FileShare.None))
            using (var archive = new ZipArchive(fs, ZipArchiveMode.Create, leaveOpen: false))
            {
                foreach (var rawPath in sourcePaths)
                {
                    ct.ThrowIfCancellationRequested();
                    if (string.IsNullOrWhiteSpace(rawPath)) continue;
                    var srcFull = Path.GetFullPath(rawPath);

                    if (File.Exists(srcFull))
                    {
                        if (string.Equals(srcFull, fullDest, StringComparison.OrdinalIgnoreCase)) continue;
                        if (IsPathExcludedOrHidden(srcFull))
                        {
                            skipped++;
                            continue;
                        }
                        var entryName = Path.GetFileName(srcFull);
                        if (seenEntries.Add(entryName))
                        {
                            archive.CreateEntryFromFile(srcFull, entryName, CompressionLevel.Optimal);
                            added++;
                        }
                    }
                    else if (Directory.Exists(srcFull))
                    {
                        var rootName = Path.GetFileName(srcFull.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar));
                        AddDirectoryRecursive(archive, srcFull, rootName, fullDest, seenEntries, ref added, ref skipped, ct);
                    }
                }
            }

            if (added == 0)
                throw new ReaderException("No eligible non-excluded files were found to compress.");

            File.Move(tempZip, fullDest, overwrite: true);
            return (added, skipped);
        }
        finally
        {
            try { if (File.Exists(tempZip)) File.Delete(tempZip); } catch { }
        }
    }

    private static void AddDirectoryRecursive(
        ZipArchive archive,
        string dirPath,
        string relPrefix,
        string fullDestZip,
        HashSet<string> seenEntries,
        ref int added,
        ref int skipped,
        CancellationToken ct)
    {
        var opts = new EnumerationOptions { AttributesToSkip = 0, IgnoreInaccessible = true };
        foreach (var entry in new DirectoryInfo(dirPath).EnumerateFileSystemInfos("*", opts))
        {
            ct.ThrowIfCancellationRequested();
            if ((entry.Attributes & (FileAttributes.Hidden | FileAttributes.System | FileAttributes.ReparsePoint)) != 0 ||
                FileExclusionFilter.ShouldExclude(entry.Name))
            {
                if ((entry.Attributes & FileAttributes.Directory) == 0) skipped++;
                continue;
            }

            var childRel = string.IsNullOrEmpty(relPrefix) ? entry.Name : $"{relPrefix}/{entry.Name}";
            if ((entry.Attributes & FileAttributes.Directory) != 0)
            {
                AddDirectoryRecursive(archive, entry.FullName, childRel, fullDestZip, seenEntries, ref added, ref skipped, ct);
            }
            else if (!string.Equals(entry.FullName, fullDestZip, StringComparison.OrdinalIgnoreCase))
            {
                if (seenEntries.Add(childRel))
                {
                    archive.CreateEntryFromFile(entry.FullName, childRel, CompressionLevel.Optimal);
                    added++;
                }
            }
        }
    }

    private static bool ContainsDotDotSegment(string normalizedPath) =>
        normalizedPath.Split('/', StringSplitOptions.RemoveEmptyEntries)
            .Any(seg => seg == "..");

    private static bool IsEntryPrivacyExcluded(string normalizedPath)
    {
        var parts = normalizedPath.Split('/', StringSplitOptions.RemoveEmptyEntries);
        foreach (var part in parts)
        {
            if (part.Equals("__MACOSX", StringComparison.OrdinalIgnoreCase)) return true;
            if (FileExclusionFilter.ShouldExclude(part)) return true;
        }
        return false;
    }

    private static bool IsPathExcludedOrHidden(string path)
    {
        if (FileExclusionFilter.ShouldExclude(path)) return true;
        try
        {
            var attrs = File.GetAttributes(path);
            return (attrs & (FileAttributes.Hidden | FileAttributes.System | FileAttributes.ReparsePoint)) != 0;
        }
        catch
        {
            return true;
        }
    }
}

// ---------- 4. Document Thumbnail / EPUB Cover Extractor (WD-PARITY-DOCTHUMBS) ----------

internal static class EpubCoverExtractor
{
    private const int MaxCoverBytes = 4 * 1024 * 1024;
    private static readonly XNamespace ContainerNs = "urn:oasis:names:tc:opendocument:xmlns:container";

    internal static byte[]? TryExtractEpubCover(string epubPath)
    {
        var full = Path.GetFullPath(epubPath);
        if (FileExclusionFilter.ShouldExclude(full) || !File.Exists(full)) return null;

        try
        {
            using var fs = new FileStream(full, FileMode.Open, FileAccess.Read, FileShare.Read);
            using var archive = new ZipArchive(fs, ZipArchiveMode.Read, leaveOpen: false);

            var container = archive.GetEntry("META-INF/container.xml");
            if (container is null) return null;
            using var cs = container.Open();
            var containerDoc = XDocument.Load(cs);
            var opfPath = containerDoc.Descendants(ContainerNs + "rootfile").Select(e => e.Attribute("full-path")?.Value).FirstOrDefault(v => !string.IsNullOrWhiteSpace(v))
                          ?? containerDoc.Descendants().FirstOrDefault(e => e.Name.LocalName == "rootfile")?.Attribute("full-path")?.Value;
            if (string.IsNullOrWhiteSpace(opfPath)) return null;

            var normalizedOpf = opfPath.Replace('\\', '/').TrimStart('/');
            var opfEntry = archive.GetEntry(normalizedOpf);
            if (opfEntry is null) return null;
            var opfDir = Path.GetDirectoryName(normalizedOpf)?.Replace('\\', '/') ?? "";
            using var os = opfEntry.Open();
            var opfDoc = XDocument.Load(os);
            var opfNs = opfDoc.Root?.Name.Namespace ?? XNamespace.None;

            string? coverId = opfDoc.Descendants(opfNs + "meta")
                .Concat(opfDoc.Descendants().Where(e => e.Name.LocalName == "meta"))
                .FirstOrDefault(e => string.Equals(e.Attribute("name")?.Value, "cover", StringComparison.OrdinalIgnoreCase))
                ?.Attribute("content")?.Value;

            var manifestItems = opfDoc.Descendants(opfNs + "item")
                .Concat(opfDoc.Descendants().Where(e => e.Name.LocalName == "item"))
                .Distinct()
                .ToArray();

            var coverItem = manifestItems.FirstOrDefault(e =>
                    (e.Attribute("properties")?.Value ?? "").Split(' ', StringSplitOptions.RemoveEmptyEntries)
                    .Contains("cover-image", StringComparer.OrdinalIgnoreCase))
                ?? (!string.IsNullOrEmpty(coverId)
                    ? manifestItems.FirstOrDefault(e => string.Equals(e.Attribute("id")?.Value, coverId, StringComparison.OrdinalIgnoreCase))
                    : null)
                ?? manifestItems.FirstOrDefault(e =>
                    (e.Attribute("media-type")?.Value ?? "").StartsWith("image/", StringComparison.OrdinalIgnoreCase) &&
                    ((e.Attribute("id")?.Value ?? "").Contains("cover", StringComparison.OrdinalIgnoreCase) ||
                     (e.Attribute("href")?.Value ?? "").Contains("cover", StringComparison.OrdinalIgnoreCase)));

            var href = coverItem?.Attribute("href")?.Value;
            if (string.IsNullOrWhiteSpace(href)) return null;

            var unescaped = Uri.UnescapeDataString(href);
            var entryPath = string.IsNullOrEmpty(opfDir) ? unescaped : $"{opfDir}/{unescaped}";
            entryPath = entryPath.Replace('\\', '/').TrimStart('/');
            var imgEntry = archive.GetEntry(entryPath)
                ?? archive.Entries.FirstOrDefault(e => e.FullName.Equals(entryPath, StringComparison.OrdinalIgnoreCase));
            if (imgEntry is null || imgEntry.Length <= 0 || imgEntry.Length > MaxCoverBytes) return null;

            using var imgStream = imgEntry.Open();
            using var ms = new MemoryStream();
            imgStream.CopyTo(ms);
            return ms.ToArray();
        }
        catch (Exception ex) when (ex is IOException or InvalidDataException or XmlException or UnauthorizedAccessException)
        {
            return null;
        }
    }
}

// ---------- 5. Specialized Viewers: CBZ Comic, DXF CAD, ICS/VCF PIM (WD-PARITY-VIEWERS) ----------

internal static class CbzComicArchive
{
    private const long MaxPageBytes = 16L * 1024 * 1024;
    private static readonly string[] ImageExts = [".png", ".jpg", ".jpeg", ".webp", ".gif", ".bmp"];

    internal static IReadOnlyList<string> ListPages(string cbzPath)
    {
        var full = Path.GetFullPath(cbzPath);
        if (FileExclusionFilter.ShouldExclude(full))
            throw new ReaderException("This comic archive is excluded by Makaw's privacy rules.");

        using var fs = new FileStream(full, FileMode.Open, FileAccess.Read, FileShare.Read);
        using var archive = new ZipArchive(fs, ZipArchiveMode.Read, leaveOpen: false);

        return archive.Entries
            .Select(e => e.FullName.Replace('\\', '/'))
            .Where(name => !name.EndsWith('/') &&
                           !name.Contains("__MACOSX", StringComparison.OrdinalIgnoreCase) &&
                           !FileExclusionFilter.ShouldExclude(name) &&
                           ImageExts.Contains(Path.GetExtension(name), StringComparer.OrdinalIgnoreCase))
            .OrderBy(name => name, NaturalSortComparer.Instance)
            .ToArray();
    }

    internal static byte[] ReadPageBytes(string cbzPath, string entryName)
    {
        var full = Path.GetFullPath(cbzPath);
        using var fs = new FileStream(full, FileMode.Open, FileAccess.Read, FileShare.Read);
        using var archive = new ZipArchive(fs, ZipArchiveMode.Read, leaveOpen: false);
        var entry = archive.GetEntry(entryName)
            ?? archive.Entries.FirstOrDefault(e => e.FullName.Replace('\\', '/').Equals(entryName, StringComparison.OrdinalIgnoreCase))
            ?? throw new ReaderException($"Page not found inside CBZ: {entryName}");

        if (entry.Length > MaxPageBytes)
            throw new ReaderException("Comic page image exceeds 16 MB safety limit.");

        using var src = entry.Open();
        using var ms = new MemoryStream();
        src.CopyTo(ms);
        return ms.ToArray();
    }
}

internal abstract record DxfEntity(string Layer);
internal sealed record DxfLine(string Layer, double X1, double Y1, double X2, double Y2) : DxfEntity(Layer);
internal sealed record DxfCircle(string Layer, double Cx, double Cy, double Radius) : DxfEntity(Layer);
internal sealed record DxfArc(string Layer, double Cx, double Cy, double Radius, double StartDeg, double EndDeg) : DxfEntity(Layer);
internal sealed record DxfPolyline(string Layer, IReadOnlyList<(double X, double Y)> Points, bool Closed) : DxfEntity(Layer);
internal sealed record DxfTextLabel(string Layer, double X, double Y, double Height, string Text) : DxfEntity(Layer);

internal sealed record DxfDrawing(
    IReadOnlyList<DxfEntity> Entities,
    IReadOnlyList<string> Layers,
    double MinX,
    double MinY,
    double MaxX,
    double MaxY);

internal static class DxfDrawingParser
{
    internal static DxfDrawing Parse(string content)
    {
        var entities = new List<DxfEntity>();
        var layers = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        using var reader = new StringReader(content ?? "");
        var inEntities = false;
        string? curSectionType = null;

        string? curKind = null;
        string curLayer = "0";
        double x1 = 0, y1 = 0, x2 = 0, y2 = 0, radius = 0, startDeg = 0, endDeg = 360, height = 10;
        string curText = "";
        int polyFlags = 0;
        var polyPts = new List<(double X, double Y)>();
        double? pendingPolyX = null;

        void FlushEntity()
        {
            if (curKind is null) return;
            layers.Add(curLayer);
            switch (curKind)
            {
                case "LINE":
                    entities.Add(new DxfLine(curLayer, x1, y1, x2, y2));
                    break;
                case "CIRCLE":
                    entities.Add(new DxfCircle(curLayer, x1, y1, Math.Abs(radius)));
                    break;
                case "ARC":
                    entities.Add(new DxfArc(curLayer, x1, y1, Math.Abs(radius), startDeg, endDeg));
                    break;
                case "LWPOLYLINE":
                    if (polyPts.Count >= 2)
                        entities.Add(new DxfPolyline(curLayer, polyPts.ToArray(), (polyFlags & 1) != 0));
                    break;
                case "TEXT" or "MTEXT":
                    if (!string.IsNullOrWhiteSpace(curText))
                        entities.Add(new DxfTextLabel(curLayer, x1, y1, height, curText));
                    break;
            }
            curKind = null;
            curLayer = "0";
            x1 = y1 = x2 = y2 = radius = startDeg = 0;
            endDeg = 360;
            height = 10;
            curText = "";
            polyFlags = 0;
            polyPts.Clear();
            pendingPolyX = null;
        }

        while (true)
        {
            var codeLine = reader.ReadLine();
            var valLine = reader.ReadLine();
            if (codeLine is null || valLine is null) break;

            if (!int.TryParse(codeLine.Trim(), NumberStyles.Integer, CultureInfo.InvariantCulture, out var code))
                continue;
            var val = valLine.Trim();

            if (code == 0)
            {
                FlushEntity();
                if (val == "SECTION") { curSectionType = "WAIT"; continue; }
                if (val == "ENDSEC") { inEntities = false; curSectionType = null; continue; }
                if (val == "EOF") break;
                if (inEntities) curKind = val;
                continue;
            }

            if (curSectionType == "WAIT" && code == 2)
            {
                inEntities = val.Equals("ENTITIES", StringComparison.OrdinalIgnoreCase);
                curSectionType = val;
                continue;
            }

            if (!inEntities || curKind is null) continue;

            if (code == 8)
            {
                curLayer = string.IsNullOrWhiteSpace(val) ? "0" : val;
                continue;
            }

            if (code == 1) { curText = val; continue; }
            if (code == 70 && int.TryParse(val, NumberStyles.Integer, CultureInfo.InvariantCulture, out var flag))
            {
                polyFlags = flag;
                continue;
            }

            if (!double.TryParse(val, NumberStyles.Float, CultureInfo.InvariantCulture, out var num))
                continue;

            switch (code)
            {
                case 10:
                    if (curKind == "LWPOLYLINE") pendingPolyX = num;
                    else x1 = num;
                    break;
                case 20:
                    if (curKind == "LWPOLYLINE")
                    {
                        if (pendingPolyX is { } px)
                        {
                            polyPts.Add((px, num));
                            pendingPolyX = null;
                        }
                    }
                    else y1 = num;
                    break;
                case 11: x2 = num; break;
                case 21: y2 = num; break;
                case 40:
                    if (curKind is "TEXT" or "MTEXT") height = num;
                    else radius = num;
                    break;
                case 50: startDeg = num; break;
                case 51: endDeg = num; break;
            }
        }
        FlushEntity();

        var minX = double.PositiveInfinity;
        var minY = double.PositiveInfinity;
        var maxX = double.NegativeInfinity;
        var maxY = double.NegativeInfinity;

        void Expand(double x, double y)
        {
            if (x < minX) minX = x;
            if (y < minY) minY = y;
            if (x > maxX) maxX = x;
            if (y > maxY) maxY = y;
        }

        foreach (var e in entities)
        {
            switch (e)
            {
                case DxfLine l:
                    Expand(l.X1, l.Y1);
                    Expand(l.X2, l.Y2);
                    break;
                case DxfCircle c:
                    Expand(c.Cx - c.Radius, c.Cy - c.Radius);
                    Expand(c.Cx + c.Radius, c.Cy + c.Radius);
                    break;
                case DxfArc a:
                    Expand(a.Cx - a.Radius, a.Cy - a.Radius);
                    Expand(a.Cx + a.Radius, a.Cy + a.Radius);
                    break;
                case DxfPolyline pl:
                    foreach (var (px, py) in pl.Points) Expand(px, py);
                    break;
                case DxfTextLabel t:
                    Expand(t.X, t.Y);
                    break;
            }
        }

        if (double.IsPositiveInfinity(minX))
        {
            minX = minY = 0;
            maxX = maxY = 100;
        }

        return new DxfDrawing(entities, layers.OrderBy(l => l, StringComparer.OrdinalIgnoreCase).ToArray(), minX, minY, maxX, maxY);
    }
}

internal sealed record PimEvent(string Summary, string Start, string End, string Location, string Description, string Url);
internal sealed record PimContact(string FullName, string Email, string Phone, string Organization, string Title, string Url, string Note);

internal static class PimParser
{
    internal static IReadOnlyList<PimEvent> ParseIcs(string content)
    {
        var events = new List<PimEvent>();
        string? summary = null, start = null, end = null, location = null, description = null, url = null;
        var inEvent = false;

        foreach (var rawLine in UnfoldLines(content))
        {
            if (rawLine.Equals("BEGIN:VEVENT", StringComparison.OrdinalIgnoreCase))
            {
                inEvent = true;
                summary = start = end = location = description = url = null;
                continue;
            }
            if (rawLine.Equals("END:VEVENT", StringComparison.OrdinalIgnoreCase))
            {
                if (inEvent)
                {
                    events.Add(new PimEvent(
                        summary ?? "Untitled Event",
                        start ?? "",
                        end ?? "",
                        location ?? "",
                        description ?? "",
                        url ?? ""));
                }
                inEvent = false;
                continue;
            }
            if (!inEvent) continue;

            if (!TrySplitProperty(rawLine, out var propName, out var propValue)) continue;
            switch (propName)
            {
                case "SUMMARY": summary = UnescapePimText(propValue); break;
                case "DTSTART": start = propValue; break;
                case "DTEND": end = propValue; break;
                case "LOCATION": location = UnescapePimText(propValue); break;
                case "DESCRIPTION": description = UnescapePimText(propValue); break;
                case "URL": url = propValue; break;
            }
        }

        return events;
    }

    internal static IReadOnlyList<PimContact> ParseVcf(string content)
    {
        var contacts = new List<PimContact>();
        string? fn = null, email = null, tel = null, org = null, title = null, url = null, note = null;
        var inCard = false;

        foreach (var rawLine in UnfoldLines(content))
        {
            if (rawLine.Equals("BEGIN:VCARD", StringComparison.OrdinalIgnoreCase))
            {
                inCard = true;
                fn = email = tel = org = title = url = note = null;
                continue;
            }
            if (rawLine.Equals("END:VCARD", StringComparison.OrdinalIgnoreCase))
            {
                if (inCard)
                {
                    contacts.Add(new PimContact(
                        fn ?? "Unnamed Contact",
                        email ?? "",
                        tel ?? "",
                        org ?? "",
                        title ?? "",
                        url ?? "",
                        note ?? ""));
                }
                inCard = false;
                continue;
            }
            if (!inCard) continue;

            if (!TrySplitProperty(rawLine, out var propName, out var propValue)) continue;
            switch (propName)
            {
                case "FN": fn ??= UnescapePimText(propValue); break;
                case "N":
                    if (string.IsNullOrEmpty(fn))
                        fn = UnescapePimText(string.Join(' ', propValue.Split(';', StringSplitOptions.RemoveEmptyEntries).Reverse()));
                    break;
                case "EMAIL": email = string.IsNullOrEmpty(email) ? propValue : $"{email}, {propValue}"; break;
                case "TEL": tel = string.IsNullOrEmpty(tel) ? propValue : $"{tel}, {propValue}"; break;
                case "ORG": org = UnescapePimText(propValue.Replace(';', ' ').Trim()); break;
                case "TITLE": title = UnescapePimText(propValue); break;
                case "URL": url ??= propValue; break;
                case "NOTE": note = UnescapePimText(propValue); break;
            }
        }

        return contacts;
    }

    private static IEnumerable<string> UnfoldLines(string content)
    {
        if (string.IsNullOrEmpty(content)) yield break;
        var normalized = content.Replace("\r\n", "\n").Replace('\r', '\n');
        var rawLines = normalized.Split('\n');
        var current = new StringBuilder();
        foreach (var line in rawLines)
        {
            if (line.Length > 0 && (line[0] == ' ' || line[0] == '\t') && current.Length > 0)
            {
                current.Append(line.AsSpan(1));
            }
            else
            {
                if (current.Length > 0) yield return current.ToString();
                current.Clear();
                current.Append(line);
            }
        }
        if (current.Length > 0) yield return current.ToString();
    }

    private static bool TrySplitProperty(string line, out string propName, out string value)
    {
        var colon = line.IndexOf(':');
        if (colon <= 0)
        {
            propName = "";
            value = "";
            return false;
        }
        var rawKey = line[..colon];
        var semi = rawKey.IndexOf(';');
        propName = (semi >= 0 ? rawKey[..semi] : rawKey).Trim().ToUpperInvariant();
        value = line[(colon + 1)..].Trim();
        return propName.Length > 0;
    }

    private static string UnescapePimText(string value) =>
        value.Replace("\\n", "\n", StringComparison.OrdinalIgnoreCase)
             .Replace("\\,", ",")
             .Replace("\\;", ";")
             .Replace("\\\\", "\\");
}

// ---------- 6. In-Reader Link Preview Sanitizer & Extractor (WD-PARITY-READERWEB) ----------

internal static partial class ReaderLinkHelper
{
    internal static string? SanitizeExternalUrl(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw)) return null;
        var trimmed = raw.Trim().TrimEnd('.', ',', ';', ')', ']', '>', '"', '\'');
        if (!Uri.TryCreate(trimmed, UriKind.Absolute, out var uri)) return null;
        if (!string.Equals(uri.Scheme, Uri.UriSchemeHttp, StringComparison.OrdinalIgnoreCase) &&
            !string.Equals(uri.Scheme, Uri.UriSchemeHttps, StringComparison.OrdinalIgnoreCase))
        {
            return null;
        }
        return uri.AbsoluteUri;
    }

    internal static IReadOnlyList<string> ExtractUrls(string? text, int maxUrls = 50)
    {
        if (string.IsNullOrWhiteSpace(text)) return [];
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var result = new List<string>();

        foreach (Match m in UrlRegex().Matches(text))
        {
            var safe = SanitizeExternalUrl(m.Value);
            if (safe is not null && seen.Add(safe))
            {
                result.Add(safe);
                if (result.Count >= maxUrls) break;
            }
        }
        return result;
    }

    [GeneratedRegex(@"https?://[^\s<>""'()\[\]{}]+", RegexOptions.IgnoreCase)]
    private static partial Regex UrlRegex();
}
