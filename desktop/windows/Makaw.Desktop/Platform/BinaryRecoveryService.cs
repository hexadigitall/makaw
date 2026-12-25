using System.Buffers.Binary;
using System.IO.Compression;
using System.Text;
using System.Text.RegularExpressions;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

internal sealed record BinaryRecoveryResult(
    string FileName,
    string Extension,
    string FormatLabel,
    string DetectedSignature,
    long FileSizeBytes,
    bool IsDrmOrEncrypted,
    string? ProtectionNotice,
    IReadOnlyList<(string Key, string Value)> Metadata,
    string RecoveredText,
    byte[]? EmbeddedPreviewImageBytes,
    byte[]? EmbeddedPdfBytes,
    string SuggestedSaveExtension,
    string? RecommendedBridgeToolId);

/// <summary>
/// Pure-.NET Tier-3 / Tier-4 Binary Recovery Inspector and Save-As exporter for proprietary legacy documents,
/// spreadsheets, print/DjVu specs, DTP/OneNote packages, legacy DRM/proprietary e-books, and binary CAD formats.
/// Never alters source bytes and fails closed on encrypted / DRM-protected containers.
/// </summary>
internal static class BinaryRecoveryService
{
    private const long MaxInspectBytes = 64L * 1024 * 1024;
    private const int MaxRecoveryTextChars = 64 * 1024;
    private static readonly Encoding Win1252;

    static BinaryRecoveryService()
    {
        Encoding.RegisterProvider(CodePagesEncodingProvider.Instance);
        Win1252 = Encoding.GetEncoding(1252);
    }

    internal static BinaryRecoveryResult InspectAndRecover(string path)
    {
        var full = Path.GetFullPath(path);
        if (FileExclusionFilter.ShouldExclude(full))
            throw new ReaderException("This file is excluded by Makaw’s privacy rules.");

        var info = new FileInfo(full);
        if (!info.Exists)
            throw new ReaderException("Selected file does not exist.");
        if (info.Length > MaxInspectBytes)
            throw new ReaderException("Binary recovery inspector caps files at 64 MB.");

        var ext = Path.GetExtension(full).ToLowerInvariant().TrimStart('.');
        var spec = FolioFormatRegistry.GetOrFallback(ext);
        var bytes = File.ReadAllBytes(full);
        var meta = new List<(string Key, string Value)>();
        byte[]? previewImg = null;
        byte[]? previewPdf = null;
        var isDrm = false;
        string? protectionNotice = null;
        var recovered = "";
        var sigLabel = DetectMagicSignature(bytes);
        var bridge = RecommendedBridgeFor(ext);
        var saveExt = ext is "wk3" or "wk4" or "123" or "sdc" or "qpw" or "wb3" ? ".csv" : ".md";

        if (ext is "pages" or "numbers" or "key")
        {
            if (FolioFormatRegistry.LooksLikeZip(bytes))
            {
                using var ms = new MemoryStream(bytes);
                using var zip = new ZipArchive(ms, ZipArchiveMode.Read, leaveOpen: false);
                sigLabel = $"Apple iWork ZIP ({zip.Entries.Count} entries)";
                meta.Add(("Package Entries", zip.Entries.Count.ToString()));

                var pdfEntry = zip.Entries.FirstOrDefault(e => e.FullName.Equals("QuickLook/Preview.pdf", StringComparison.OrdinalIgnoreCase));
                if (pdfEntry is not null && pdfEntry.Length <= 24 * 1024 * 1024)
                {
                    using var ps = pdfEntry.Open();
                    using var pms = new MemoryStream();
                    ps.CopyTo(pms);
                    var candidate = pms.ToArray();
                    if (FolioFormatRegistry.LooksLikePdf(candidate))
                    {
                        previewPdf = candidate;
                        meta.Add(("QuickLook PDF", $"{candidate.Length:N0} bytes"));
                    }
                }

                var thumbEntry = zip.Entries.FirstOrDefault(e =>
                    e.FullName.Equals("QuickLook/Thumbnail.jpg", StringComparison.OrdinalIgnoreCase) ||
                    e.FullName.Equals("QuickLook/Thumbnail.png", StringComparison.OrdinalIgnoreCase));
                if (thumbEntry is not null && thumbEntry.Length <= 4 * 1024 * 1024)
                {
                    using var ts = thumbEntry.Open();
                    using var tms = new MemoryStream();
                    ts.CopyTo(tms);
                    previewImg = tms.ToArray();
                }

                recovered = ExtractPrintableRuns(bytes, includeUtf16: false);
            }
            saveExt = ".docx";
        }
        else if (ext is "ps" or "eps")
        {
            var head = Win1252.GetString(bytes, 0, Math.Min(bytes.Length, 16384));
            if (bytes.Length >= 30 && bytes[0] == 0xC5 && bytes[1] == 0xD0 && bytes[2] == 0xD3 && bytes[3] == 0xC6)
            {
                sigLabel = "DOS Binary EPS (0xC5D0D3C6)";
                var tiffLen = (int)BinaryPrimitives.ReadUInt32LittleEndian(bytes.AsSpan(24, 4));
                var tiffOff = (int)BinaryPrimitives.ReadUInt32LittleEndian(bytes.AsSpan(20, 4));
                if (tiffOff > 0 && tiffLen > 8 && tiffOff + tiffLen <= bytes.Length)
                    meta.Add(("Embedded TIFF Preview", $"{tiffLen:N0} bytes"));
            }
            else if (head.Contains("%!PS-Adobe", StringComparison.Ordinal))
            {
                sigLabel = ext == "eps" ? "EPSF PostScript (%!PS-Adobe EPSF)" : "PostScript (%!PS-Adobe)";
            }

            foreach (Match m in Regex.Matches(head, @"^%%(Title|Creator|Pages|BoundingBox|CreationDate):\s*(.+)$", RegexOptions.Multiline))
                meta.Add((m.Groups[1].Value.Trim(), m.Groups[2].Value.Trim()));

            var textLiterals = Regex.Matches(Win1252.GetString(bytes, 0, Math.Min(bytes.Length, 512 * 1024)), @"\(([^()\r\n]{2,140})\)")
                .Select(m => m.Groups[1].Value.Trim())
                .Distinct(StringComparer.Ordinal)
                .Take(200);
            recovered = string.Join("\n", textLiterals);
        }
        else if (ext == "djvu")
        {
            if (bytes.Length >= 16 && bytes.AsSpan(0, 8).SequenceEqual("AT&TFORM"u8))
            {
                var formKind = Encoding.ASCII.GetString(bytes, 12, 4);
                sigLabel = $"DjVu IFF Container (AT&TFORM/{formKind})";
                meta.Add(("DjVu Kind", formKind == "DJVM" ? "Multi-page Document (DJVM)" : "Single-page (DJVU)"));
            }
            recovered = ExtractAsciiRuns(bytes);
            saveExt = ".txt";
        }
        else if (ext == "dwg")
        {
            if (bytes.Length >= 6)
            {
                var ver = Encoding.ASCII.GetString(bytes, 0, 6);
                var friendly = ver switch
                {
                    "AC1032" => "AutoCAD 2018–2026 (AC1032)",
                    "AC1027" => "AutoCAD 2013–2017 (AC1027)",
                    "AC1024" => "AutoCAD 2010–2012 (AC1024)",
                    "AC1021" => "AutoCAD 2007–2009 (AC1021)",
                    "AC1018" => "AutoCAD 2004–2006 (AC1018)",
                    "AC1015" => "AutoCAD 2000–2002 (AC1015)",
                    "AC1014" => "AutoCAD R14 (AC1014)",
                    _ => ver.StartsWith("AC10", StringComparison.Ordinal) ? $"AutoCAD DWG ({ver})" : sigLabel,
                };
                sigLabel = friendly;
                meta.Add(("DWG Version Code", ver));
            }
            recovered = ExtractPrintableRuns(bytes, includeUtf16: false);
        }
        else if (ext == "cdr")
        {
            if (FolioFormatRegistry.LooksLikeZip(bytes))
            {
                using var ms = new MemoryStream(bytes);
                using var zip = new ZipArchive(ms, ZipArchiveMode.Read, leaveOpen: false);
                sigLabel = $"CorelDRAW ZIP Container ({zip.Entries.Count} entries)";
                var thumb = zip.Entries.FirstOrDefault(e =>
                    e.FullName.Contains("thumbnail", StringComparison.OrdinalIgnoreCase) &&
                    (e.FullName.EndsWith(".png", StringComparison.OrdinalIgnoreCase) ||
                     e.FullName.EndsWith(".jpg", StringComparison.OrdinalIgnoreCase) ||
                     e.FullName.EndsWith(".bmp", StringComparison.OrdinalIgnoreCase)));
                if (thumb is not null && thumb.Length <= 4 * 1024 * 1024)
                {
                    using var ts = thumb.Open();
                    using var tms = new MemoryStream();
                    ts.CopyTo(tms);
                    previewImg = tms.ToArray();
                    meta.Add(("Embedded Thumbnail", $"{thumb.FullName} ({previewImg.Length:N0} bytes)"));
                }
            }
            else if (bytes.Length >= 12 && bytes.AsSpan(0, 4).SequenceEqual("RIFF"u8))
            {
                sigLabel = $"CorelDRAW RIFF ({Encoding.ASCII.GetString(bytes, 8, 4)})";
            }
            recovered = ExtractPrintableRuns(bytes, includeUtf16: true);
        }
        else if (ext is "kfx" or "lit" or "lrf" or "lrx" or "rb" or "snb")
        {
            if (ext == "lrx" || (bytes.Length >= 6 && bytes.AsSpan(0, 6).SequenceEqual("L\0R\0X\0"u8)))
            {
                sigLabel = "Sony BBeB Encrypted (LRX)";
                isDrm = true;
                protectionNotice = "DRM-protected Sony LRX e-book. Makaw fails closed and does not bypass DRM.";
            }
            else if (ext == "kfx" && (IndexOfAscii(bytes, "DRMION") >= 0 || IndexOfAscii(bytes, "voucher") >= 0))
            {
                sigLabel = "Amazon KFX DRM Container";
                isDrm = true;
                protectionNotice = "DRM-protected Kindle KFX container. Makaw fails closed and does not strip DRM.";
            }
            else if (ext == "lit" && bytes.Length >= 8 && bytes.AsSpan(0, 8).SequenceEqual("ITOLITLS"u8))
            {
                sigLabel = "Microsoft Reader (ITOLITLS)";
            }
            else if (ext == "rb" && bytes.Length >= 4 && bytes[0] == 0xB0 && bytes[1] == 0x0C)
            {
                sigLabel = "Rocket eBook (0xB00CB00C)";
            }
            else if (ext == "snb" && bytes.Length >= 8 && bytes.AsSpan(0, 8).SequenceEqual("SNBP000B"u8))
            {
                sigLabel = "Shanda Bambook (SNBP000B)";
            }

            if (!isDrm) recovered = ExtractPrintableRuns(bytes, includeUtf16: ext is "lrf" or "lit");
        }
        else if (ext is "indd" or "qxp" or "pub" or "pmd" or "one" or "onepkg")
        {
            byte[] inddMagic = [0x06, 0x06, 0xED, 0xF5, 0xD8, 0x1D, 0x46, 0xE5];
            byte[] oneMagic = [0xE4, 0x52, 0x5C, 0x7B, 0x8C, 0xD8, 0xA7, 0x4D];
            if (bytes.Length >= 8 && bytes.AsSpan(0, 8).SequenceEqual(inddMagic))
                sigLabel = "Adobe InDesign Document (GUID 0606EDF5)";
            else if (bytes.Length >= 8 && bytes.AsSpan(0, 8).SequenceEqual(oneMagic))
                sigLabel = "Microsoft OneNote Section (MS-ONE)";
            else if (bytes.Length >= 4 && bytes.AsSpan(0, 4).SequenceEqual("MSCF"u8))
                sigLabel = "Microsoft CAB Package (.onepkg)";
            else if (bytes.Length >= 8 && (Win1252.GetString(bytes, 0, Math.Min(32, bytes.Length)).Contains("MMXPR", StringComparison.Ordinal) ||
                                           Win1252.GetString(bytes, 0, Math.Min(32, bytes.Length)).Contains("IIXPR", StringComparison.Ordinal)))
                sigLabel = "QuarkXPress Project (XPR)";

            recovered = ExtractPrintableRuns(bytes, includeUtf16: true);
        }
        else
        {
            // .hwp, .wpd, .wps, .wri, .lwp, .sdw, .mcw, .mwd, .cwk, .wk3, .wk4, .123, .sdc, .qpw, .wb3, .sdd, .vsd, .cgm, .xar
            if (ext == "wpd" && bytes.Length >= 4 && bytes[0] == 0xFF && bytes[1] == 'W' && bytes[2] == 'P' && bytes[3] == 'C')
                sigLabel = "Corel WordPerfect (0xFF WPC)";
            else if (ext == "wri" && bytes.Length >= 2 && bytes[0] == 0x31 && bytes[1] == 0xBE)
                sigLabel = "Windows Write (0x31BE)";
            else if (ext == "cwk" && bytes.Length >= 8 && bytes.AsSpan(4, 4).SequenceEqual("BOBO"u8))
                sigLabel = "ClarisWorks / AppleWorks (BOBO)";
            else if (ext == "xar" && bytes.Length >= 4 && bytes.AsSpan(0, 4).SequenceEqual("XARA"u8))
                sigLabel = "Xara Vector Graphics (XARA)";
            else if (ext == "hwp" && IndexOfAscii(bytes, "HWP Document File") >= 0)
                sigLabel = "Hangul HWP 5.0 (OLE2 CFBF)";

            recovered = ExtractPrintableRuns(bytes, includeUtf16: ext is "hwp" or "vsd" or "qpw" or "wb3" or "pub");
        }

        meta.Insert(0, ("Format", $"{spec.Label} (.{ext.ToUpperInvariant()})"));
        meta.Insert(1, ("Container / Signature", sigLabel));
        meta.Add(("File Size", FormatBytes(info.Length)));
        if (!string.IsNullOrEmpty(bridge) && !isDrm)
            meta.Add(("Optional CLI Bridge", bridge));

        if (recovered.Length > MaxRecoveryTextChars)
            recovered = recovered[..MaxRecoveryTextChars];

        return new BinaryRecoveryResult(
            info.Name,
            ext,
            spec.Label,
            sigLabel,
            info.Length,
            isDrm,
            protectionNotice,
            meta,
            recovered,
            previewImg,
            previewPdf,
            saveExt,
            bridge);
    }

    internal static void SaveRecoveredContent(string targetPath, BinaryRecoveryResult recovery)
    {
        var full = Path.GetFullPath(targetPath);
        if (FileExclusionFilter.ShouldExclude(full))
            throw new ReaderException("This output path is excluded by Makaw’s privacy rules.");

        var ext = Path.GetExtension(full).ToLowerInvariant();
        var title = Path.GetFileNameWithoutExtension(recovery.FileName);
        var markdown = BuildRecoveryMarkdown(recovery);

        switch (ext)
        {
            case ".docx":
                DocxWriter.SaveDocx(full, markdown);
                break;
            case ".pdf":
            {
                var blocks = DocxWriter.BuildPdfBlocks(markdown);
                SimplePdfExporter.ExportDocumentPdf(full, title, blocks);
                break;
            }
            case ".csv":
            {
                var lines = (recovery.RecoveredText ?? "")
                    .Split('\n', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
                    .Select(l => $"\"{l.Replace("\"", "\"\"")}\"");
                WriteTextAtomic(full, string.Join("\r\n", lines));
                break;
            }
            case ".txt":
                WriteTextAtomic(full, recovery.RecoveredText ?? "");
                break;
            default:
                WriteTextAtomic(full, markdown);
                break;
        }
    }

    private static string BuildRecoveryMarkdown(BinaryRecoveryResult r)
    {
        var sb = new StringBuilder();
        sb.AppendLine($"# {Path.GetFileNameWithoutExtension(r.FileName)} (Recovered)");
        sb.AppendLine();
        foreach (var (k, v) in r.Metadata)
            sb.AppendLine($"- **{k}:** {v}");
        if (!string.IsNullOrEmpty(r.ProtectionNotice))
        {
            sb.AppendLine();
            sb.AppendLine($"> {r.ProtectionNotice}");
        }
        if (!string.IsNullOrWhiteSpace(r.RecoveredText))
        {
            sb.AppendLine();
            sb.AppendLine("## Recovered Text & Strings");
            sb.AppendLine();
            sb.AppendLine(r.RecoveredText);
        }
        return sb.ToString();
    }

    private static string FormatBytes(long bytes) => bytes switch
    {
        >= 1024L * 1024 * 1024 => $"{bytes / (1024d * 1024 * 1024):0.##} GB",
        >= 1024L * 1024 => $"{bytes / (1024d * 1024):0.#} MB",
        >= 1024L => $"{bytes / 1024d:0.#} KB",
        _ => $"{bytes} B",
    };

    private static string DetectMagicSignature(byte[] bytes)
    {
        if (FolioFormatRegistry.LooksLikePdf(bytes)) return "%PDF- Document";
        if (FolioFormatRegistry.LooksLikeZip(bytes)) return "ZIP / OPC Container (PK\\x03\\x04)";
        if (FolioFormatRegistry.LooksLikeOle2(bytes)) return "OLE2 Compound Binary (D0 CF 11 E0)";
        if (FolioFormatRegistry.LooksLikeGzip(bytes)) return "GZip Stream (1F 8B)";
        return bytes.Length >= 4
            ? $"Binary Header (0x{bytes[0]:X2}{bytes[1]:X2}{bytes[2]:X2}{bytes[3]:X2})"
            : "Short Binary Stream";
    }

    private static string? RecommendedBridgeFor(string ext) => ext switch
    {
        "hwp" or "pages" or "numbers" or "key" or "wpd" or "wps" or "wri" or "lwp" or "sdw" or "mcw" or "mwd" or "cwk"
            or "wk3" or "wk4" or "123" or "sdc" or "qpw" or "wb3" or "sdd" or "pub" or "vsd" or "cdr" => "soffice",
        "ps" or "eps" => "gswin64c",
        "lit" or "lrf" or "kfx" or "rb" or "snb" => "ebook-convert",
        "onepkg" => "7z",
        _ => null,
    };

    private static string ExtractPrintableRuns(byte[] bytes, bool includeUtf16)
    {
        var seen = new HashSet<string>(StringComparer.Ordinal);
        var list = new List<string>();

        void AddLine(string s)
        {
            var trimmed = Regex.Replace(s, @"\s+", " ").Trim();
            if (trimmed.Length < 4 || trimmed.Length > 400) return;
            if (!trimmed.Any(char.IsLetter)) return;
            if (seen.Add(trimmed) && list.Count < 400)
                list.Add(trimmed);
        }

        if (includeUtf16)
        {
            var sb16 = new StringBuilder();
            for (var i = 0; i + 1 < bytes.Length; i += 2)
            {
                var ch = (char)(bytes[i] | (bytes[i + 1] << 8));
                if (ch is >= ' ' and <= (char)0xD7A3 && !char.IsControl(ch))
                {
                    sb16.Append(ch);
                }
                else
                {
                    if (sb16.Length >= 4) AddLine(sb16.ToString());
                    sb16.Clear();
                }
            }
            if (sb16.Length >= 4) AddLine(sb16.ToString());
        }

        var sb8 = new StringBuilder();
        foreach (var b in bytes)
        {
            if (b is >= 32 and <= 126)
            {
                sb8.Append((char)b);
            }
            else
            {
                if (sb8.Length >= 6) AddLine(sb8.ToString());
                sb8.Clear();
            }
        }
        if (sb8.Length >= 6) AddLine(sb8.ToString());

        return string.Join("\n", list);
    }

    private static string ExtractAsciiRuns(byte[] bytes) => ExtractPrintableRuns(bytes, includeUtf16: false);

    private static int IndexOfAscii(byte[] haystack, string needle) =>
        haystack.AsSpan().IndexOf(Encoding.ASCII.GetBytes(needle));

    private static void WriteTextAtomic(string fullPath, string content)
    {
        var dir = Path.GetDirectoryName(fullPath) ?? ".";
        Directory.CreateDirectory(dir);
        var tmp = Path.Combine(dir, $".tmp-{Path.GetFileName(fullPath)}-{Guid.NewGuid():N}");
        File.WriteAllText(tmp, content, new UTF8Encoding(false));
        File.Move(tmp, fullPath, overwrite: true);
    }
}
