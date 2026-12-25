using System.IO.Compression;
using System.Xml;
using System.Xml.Linq;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

internal enum OfficeFileKind { Unknown, Docx, Xlsx, Pptx, Doc, Xls, Ppt, GoogleLink, MacroEnabled }

internal enum OfficeProbeState
{
    Excluded, Unsupported, LegacyAdapterRequired, ProviderLink, MacroEnabled,
    CompoundContainer, LimitExceeded, UnusableMetadata, FormatMismatch, MatchingMetadata,
}

internal readonly record struct OfficeProbeResult(OfficeFileKind Kind, OfficeProbeState State, string? MainPart = null);

// First-pass routing only. Matching metadata is not content validation, rendering support,
// or a guarantee that the rest of a package is safe. The caller owns an authorized read handle.
internal static class OfficePackageProbe
{
    internal const int MaxArchiveBytes = 64 * 1024 * 1024;
    internal const int MaxMetadataBytes = 1024 * 1024;
    internal const int MaxEntries = 2048;
    private const string OfficeRelation = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument";
    private const string StrictOfficeRelation = "http://purl.oclc.org/ooxml/officeDocument/relationships/officeDocument";
    private static readonly XNamespace Types = "http://schemas.openxmlformats.org/package/2006/content-types";
    private static readonly XNamespace Relationships = "http://schemas.openxmlformats.org/package/2006/relationships";

    internal static OfficeProbeResult Inspect(string selectedName, Stream source, CancellationToken cancellationToken = default)
    {
        cancellationToken.ThrowIfCancellationRequested();
        if (FileExclusionFilter.ShouldExclude(selectedName)) return new(OfficeFileKind.Unknown, OfficeProbeState.Excluded);
        var kind = Path.GetExtension(selectedName).ToLowerInvariant() switch
        {
            ".docx" => OfficeFileKind.Docx, ".xlsx" => OfficeFileKind.Xlsx, ".pptx" => OfficeFileKind.Pptx,
            ".doc" => OfficeFileKind.Doc, ".xls" => OfficeFileKind.Xls, ".ppt" => OfficeFileKind.Ppt,
            ".gdoc" or ".gsheet" or ".gslides" => OfficeFileKind.GoogleLink,
            ".docm" or ".xlsm" or ".pptm" => OfficeFileKind.MacroEnabled,
            _ => OfficeFileKind.Unknown,
        };
        switch (kind)
        {
            case OfficeFileKind.Unknown: return new(kind, OfficeProbeState.Unsupported);
            case OfficeFileKind.Doc or OfficeFileKind.Xls or OfficeFileKind.Ppt: return new(kind, OfficeProbeState.LegacyAdapterRequired);
            case OfficeFileKind.GoogleLink: return new(kind, OfficeProbeState.ProviderLink);
            case OfficeFileKind.MacroEnabled: return new(kind, OfficeProbeState.MacroEnabled);
        }

        if (!source.CanRead || !source.CanSeek) throw new ArgumentException("A readable, seekable source is required.", nameof(source));
        if (source.Length > MaxArchiveBytes) return new(kind, OfficeProbeState.LimitExceeded);
        var position = source.Position;
        try
        {
            if (source.Length < 8) return new(kind, OfficeProbeState.UnusableMetadata);
            source.Position = 0;
            Span<byte> signature = stackalloc byte[8];
            source.ReadExactly(signature);
            if (signature.SequenceEqual(new byte[] { 0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1 }))
                return new(kind, OfficeProbeState.CompoundContainer); // Could be protected OOXML or a different format.
            if (!signature[..4].SequenceEqual(new byte[] { 0x50, 0x4b, 0x03, 0x04 }))
                return new(kind, OfficeProbeState.UnusableMetadata);

            source.Position = 0;
            using var archive = new ZipArchive(source, ZipArchiveMode.Read, leaveOpen: true);
            if (archive.Entries.Count > MaxEntries) return new(kind, OfficeProbeState.LimitExceeded);
            var parts = new Dictionary<string, ZipArchiveEntry>(StringComparer.OrdinalIgnoreCase);
            foreach (var entry in archive.Entries)
            {
                cancellationToken.ThrowIfCancellationRequested();
                if (!parts.TryAdd(entry.FullName, entry)) return new(kind, OfficeProbeState.UnusableMetadata);
            }
            if (!parts.TryGetValue("_rels/.rels", out var rootRelationships) || !parts.TryGetValue("[Content_Types].xml", out var contentTypes))
                return new(kind, OfficeProbeState.UnusableMetadata);
            if (rootRelationships.Length > MaxMetadataBytes || contentTypes.Length > MaxMetadataBytes)
                return new(kind, OfficeProbeState.LimitExceeded);

            var relationships = ReadMetadata(rootRelationships, cancellationToken);
            var types = ReadMetadata(contentTypes, cancellationToken);
            cancellationToken.ThrowIfCancellationRequested();
            if (relationships?.Name != Relationships + "Relationships" || types?.Name != Types + "Types")
                return new(kind, OfficeProbeState.UnusableMetadata);

            var office = relationships.Elements(Relationships + "Relationship")
                .Where(element => (string?)element.Attribute("Type") is OfficeRelation or StrictOfficeRelation)
                .Take(2).ToArray();
            if (office.Length != 1 || (string?)office[0].Attribute("TargetMode") is not (null or "Internal") ||
                NormalizePart((string?)office[0].Attribute("Target")) is not { } part || !parts.ContainsKey(part))
                return new(kind, OfficeProbeState.UnusableMetadata);

            var overrides = types.Elements(Types + "Override").Where(element => string.Equals(
                (string?)element.Attribute("PartName"), "/" + part, StringComparison.OrdinalIgnoreCase)).Take(2).ToArray();
            if (overrides.Length != 1) return new(kind, OfficeProbeState.UnusableMetadata);
            var detected = (string?)overrides[0].Attribute("ContentType") switch
            {
                "application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml" => OfficeFileKind.Docx,
                "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml" => OfficeFileKind.Xlsx,
                "application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml" => OfficeFileKind.Pptx,
                _ => OfficeFileKind.Unknown,
            };
            return detected == kind ? new(kind, OfficeProbeState.MatchingMetadata, part) : new(kind, OfficeProbeState.FormatMismatch);
        }
        catch (MetadataLimitException) { return new(kind, OfficeProbeState.LimitExceeded); }
        catch (Exception error) when (error is InvalidDataException or EndOfStreamException or XmlException)
        { return new(kind, OfficeProbeState.UnusableMetadata); }
        finally { source.Position = position; }
    }

    private static XElement? ReadMetadata(ZipArchiveEntry entry, CancellationToken cancellationToken)
    {
        // Bound actual expanded bytes, not just the size reported in the ZIP directory.
        using var payload = new MemoryStream();
        using var input = entry.Open();
        Span<byte> buffer = stackalloc byte[4096];
        while (true)
        {
            cancellationToken.ThrowIfCancellationRequested();
            var count = input.Read(buffer[..Math.Min(buffer.Length, MaxMetadataBytes + 1 - (int)payload.Length)]);
            if (count == 0) break;
            if (payload.Length + count > MaxMetadataBytes) throw new MetadataLimitException();
            payload.Write(buffer[..count]);
        }
        payload.Position = 0;
        using var xml = XmlReader.Create(payload, new XmlReaderSettings
        {
            DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null, MaxCharactersInDocument = MaxMetadataBytes,
        });
        return XDocument.Load(xml).Root;
    }

    // Scope of this probe: ordinary unescaped, root-relative OPC part names. It neither
    // resolves URLs nor converts ZIP entry names to filesystem paths.
    private static string? NormalizePart(string? target)
    {
        if (string.IsNullOrEmpty(target)) return null;
        var part = target.StartsWith('/') ? target[1..] : target;
        if (part.Split('/').Any(segment => segment is "" or "." or ".." || segment.EndsWith('.') ||
            segment.Any(c => !(char.IsAsciiLetterOrDigit(c) || c is '_' or '-' or '.' or '~')))) return null;
        return part;
    }

    private sealed class MetadataLimitException : Exception;
}
