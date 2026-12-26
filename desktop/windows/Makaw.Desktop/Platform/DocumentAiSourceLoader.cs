using System.Text;
using System.Text.RegularExpressions;
using Makaw.Desktop.Domain;
using UglyToad.PdfPig.DocumentLayoutAnalysis.TextExtractor;

namespace Makaw.Desktop.Platform;

internal sealed record ResolvedAiSource(
    string EnrichedPrompt,
    IReadOnlyList<string> LoadedFileNames,
    int ImportedImageCount,
    string? ErrorMessage);

/// <summary>
/// Resolves local assignment or reference file paths (.docx, .pdf, .odt, .rtf, .txt, .md, images)
/// pasted or attached into the Docs Pro AI writer, extracting text, OCR fallback, and embedded figures read-only.
/// </summary>
internal static partial class DocumentAiSourceLoader
{
    private const int MaxAttachedFiles = 3;
    private const int MaxCharsPerFile = 42_000;

    internal static bool ContainsCandidateFilePath(string? text) =>
        !string.IsNullOrWhiteSpace(text) && FilePathRegex().IsMatch(text);

    internal static async Task<ResolvedAiSource> ResolvePromptWithFilesAsync(
        string prompt,
        IDictionary<string, byte[]> importedImages,
        CancellationToken ct)
    {
        var raw = prompt ?? "";
        var matches = FilePathRegex().Matches(raw);
        if (matches.Count == 0)
            return new ResolvedAiSource(raw, [], 0, null);

        var loadedNames = new List<string>();
        var sections = new List<string>();
        var errors = new List<string>();
        var seenPaths = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var importedImgCount = 0;

        var instructionBuilder = new StringBuilder(raw.Length);
        var cursor = 0;

        foreach (Match m in matches)
        {
            ct.ThrowIfCancellationRequested();
            if (m.Index > cursor)
                instructionBuilder.Append(raw.AsSpan(cursor, m.Index - cursor));
            cursor = m.Index + m.Length;

            var candidate = (m.Groups[1].Success ? m.Groups[1].Value : m.Groups[2].Value).Trim();
            if (candidate.Length == 0 || !seenPaths.Add(candidate)) continue;
            if (loadedNames.Count >= MaxAttachedFiles) break;

            if (!File.Exists(candidate))
            {
                errors.Add($"File not found: {candidate}");
                continue;
            }

            try
            {
                var fileName = Path.GetFileName(candidate);
                var (extracted, fileImgs) = await ReadFileAsTextForAiAsync(candidate, loadedNames.Count + 1, importedImages, ct);
                extracted = StripNoisyWatermarks(extracted);
                if (string.IsNullOrWhiteSpace(extracted))
                {
                    errors.Add($"No extractable text found in {fileName}.");
                    continue;
                }
                if (extracted.Length > MaxCharsPerFile)
                    extracted = $"{extracted[..MaxCharsPerFile]}\n\n[…truncated at {MaxCharsPerFile:N0} chars…]";

                loadedNames.Add(fileName);
                importedImgCount += fileImgs;
                sections.Add($"[Attached File: {fileName}]\n{extracted}\n[/Attached File]");
            }
            catch (OperationCanceledException) { throw; }
            catch (Exception ex)
            {
                errors.Add($"Could not read {Path.GetFileName(candidate)}: {ex.Message}");
            }
        }

        if (cursor < raw.Length)
            instructionBuilder.Append(raw.AsSpan(cursor));

        if (loadedNames.Count == 0)
        {
            var err = errors.Count > 0 ? string.Join(" ", errors) : "No readable file found at that path.";
            return new ResolvedAiSource(raw, [], 0, err);
        }

        var instruction = Regex.Replace(instructionBuilder.ToString(), @"\s{2,}", " ").Trim(' ', ':', '-', '\r', '\n');
        if (string.IsNullOrWhiteSpace(instruction))
        {
            instruction =
                "Complete, answer, and richly format the assignment from the attached file(s) below directly in Makaw Docs Pro. " +
                "Preserve any embedded ![...](makaw-img://...) figures in their appropriate sections, and add clear headings, " +
                "structured Markdown tables, equations, and clear explanations.";
        }

        var combined = $"{instruction}\n\n{string.Join("\n\n", sections)}";
        return new ResolvedAiSource(combined, loadedNames, importedImgCount, errors.Count > 0 ? string.Join(" ", errors) : null);
    }

    internal static async Task<(string Text, int ImportedCount)> ReadFileAsTextForAiAsync(
        string path,
        int fileIndex,
        IDictionary<string, byte[]> importedImages,
        CancellationToken ct)
    {
        var ext = Path.GetExtension(path).ToLowerInvariant();
        var fileName = Path.GetFileName(path);
        var dir = Path.GetDirectoryName(path) ?? throw new IOException("Invalid file directory.");

        if (ext is ".png" or ".jpg" or ".jpeg" or ".webp" or ".bmp")
        {
            var bytes = await Task.Run(() =>
            {
                using var s = LocalMusicFile.OpenReadShared(dir, path);
                using var ms = new MemoryStream();
                s.CopyTo(ms);
                return ms.ToArray();
            }, ct);
            var key = $"src{fileIndex}_img";
            importedImages[key] = bytes;
            var ocrText = WindowsOcrService.IsAvailable(out _)
                ? (await WindowsOcrService.RecognizeImageFileAsync(path, ct)).Text
                : "";
            var combined = string.IsNullOrWhiteSpace(ocrText)
                ? $"![{Path.GetFileNameWithoutExtension(fileName)}](makaw-img://{key})"
                : $"![{Path.GetFileNameWithoutExtension(fileName)}](makaw-img://{key})\n\n[Extracted Text via OCR]\n{ocrText}";
            return (combined, 1);
        }

        if (ext == ".pdf")
        {
            var pdfPigText = await Task.Run(() =>
            {
                using var stream = LocalMusicFile.OpenReadShared(dir, path);
                using var pdf = UglyToad.PdfPig.PdfDocument.Open(stream);
                var sb = new StringBuilder();
                var limit = Math.Min(pdf.NumberOfPages, 40);
                for (var p = 1; p <= limit; p++)
                {
                    ct.ThrowIfCancellationRequested();
                    var pageText = ContentOrderTextExtractor.GetText(pdf.GetPage(p));
                    if (!string.IsNullOrWhiteSpace(pageText))
                    {
                        if (sb.Length > 0) sb.AppendLine().AppendLine();
                        sb.AppendLine($"--- Page {p} ---");
                        sb.Append(pageText.Trim());
                    }
                }
                return sb.ToString();
            }, ct);

            var cleanPdfText = StripNoisyWatermarks(pdfPigText);
            if (cleanPdfText.Length < 160 && WindowsOcrService.IsAvailable(out _))
            {
                try
                {
                    using var pdfReader = await PdfReader.OpenAsync(path, ct);
                    var ocrPages = await WindowsOcrService.RecognizePdfPagesAsync(
                        pdfReader, 1, Math.Min(pdfReader.PageCount, 6), null, ct);
                    var ocrText = WindowsOcrService.CombinePagesText(ocrPages);
                    if (!string.IsNullOrWhiteSpace(ocrText))
                    {
                        return (string.IsNullOrWhiteSpace(cleanPdfText)
                            ? ocrText
                            : $"{cleanPdfText}\n\n[OCR Extracted Text from Scanned Pages]\n{ocrText}", 0);
                    }
                }
                catch (OperationCanceledException) { throw; }
                catch { /* fall back to PdfPig text below */ }
            }
            return (pdfPigText, 0);
        }

        return await Task.Run(() =>
        {
            var importedCount = 0;
            using var stream = LocalMusicFile.OpenReadShared(dir, path);
            if (ext is ".docx" or ".docm" or ".dotx" or ".dotm")
            {
                var doc = DocxBodyReader.ReadVariant(fileName, stream, ct);
                var localImgs = new Dictionary<string, byte[]>(StringComparer.OrdinalIgnoreCase);
                var rawMarkup = DocxWriter.DocxToEditableMarkup(doc, localImgs);
                var (_, body) = FolioRichCodec.ExtractLayoutAndBody(rawMarkup);
                foreach (var kv in localImgs)
                {
                    var scopedKey = $"src{fileIndex}_{kv.Key}";
                    importedImages[scopedKey] = kv.Value;
                    body = body.Replace($"makaw-img://{kv.Key}", $"makaw-img://{scopedKey}", StringComparison.OrdinalIgnoreCase);
                    importedCount++;
                }
                return (body, importedCount);
            }

            if (ext is ".odt" or ".fodt" or ".ott")
            {
                var rawMarkup = OdfDocumentService.ReadOdtAsMarkup(stream, isFlatXml: ext == ".fodt");
                return (FolioRichCodec.ExtractLayoutAndBody(rawMarkup).Body, 0);
            }

            if (ext is ".rtf" or ".doc")
                return (LegacyOfficeReader.ReadLegacyDocOrRtfAsMarkup(fileName, stream), 0);

            using var sr = new StreamReader(stream, Encoding.UTF8, detectEncodingFromByteOrderMarks: true);
            var buf = new char[MaxCharsPerFile + 1];
            var read = sr.ReadBlock(buf, 0, buf.Length);
            return (new string(buf, 0, read), 0);
        }, ct);
    }

    private static string StripNoisyWatermarks(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return "";
        return WatermarkLineRegex().Replace(text, "").Trim();
    }

    [GeneratedRegex(@"(?im)^[ \t]*(?:Downloaded by .+|lOMoARcPSD\|\d+)[ \t]*(?:\r?\n)?")]
    private static partial Regex WatermarkLineRegex();

    [GeneratedRegex(@"""([A-Za-z]:\\[^""\r\n]+\.(?:docx|docm|dotx|dotm|pdf|odt|fodt|ott|rtf|doc|txt|md|markdown|html|htm|png|jpg|jpeg|webp|bmp))""|(?<![A-Za-z0-9_""])([A-Za-z]:\\[^\r\n""<>|*?\t]+?\.(?:docx|docm|dotx|dotm|pdf|odt|fodt|ott|rtf|doc|txt|md|markdown|html|htm|png|jpg|jpeg|webp|bmp))(?=$|[\s,;)\]}""'])", RegexOptions.IgnoreCase)]
    private static partial Regex FilePathRegex();
}
