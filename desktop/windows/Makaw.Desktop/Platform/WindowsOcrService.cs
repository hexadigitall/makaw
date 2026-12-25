using System.Runtime.InteropServices.WindowsRuntime;
using System.Text;
using Makaw.Desktop.Domain;
using Windows.Globalization;
using Windows.Graphics.Imaging;
using Windows.Media.Ocr;
using Windows.Storage.Streams;

namespace Makaw.Desktop.Platform;

internal sealed record OcrPageResult(int PageNumber, string Text, int LineCount, string LanguageTag);

internal static class WindowsOcrService
{
    private static OcrEngine? TryCreateEngine()
    {
        try
        {
            return OcrEngine.TryCreateFromUserProfileLanguages()
                ?? OcrEngine.TryCreateFromLanguage(new Language("en-US"));
        }
        catch
        {
            return null;
        }
    }

    internal static bool IsAvailable(out string languageTag)
    {
        var engine = TryCreateEngine();
        languageTag = engine?.RecognizerLanguage?.LanguageTag ?? "";
        return engine is not null;
    }

    internal static async Task<OcrPageResult> RecognizeStreamAsync(IRandomAccessStream stream, int pageNumber, CancellationToken ct)
    {
        var engine = TryCreateEngine()
            ?? throw new ReaderException("Windows OCR engine is unavailable for the current OS language settings.");

        stream.Seek(0);
        var decoder = await BitmapDecoder.CreateAsync(stream).AsTask(ct);
        using var bitmap = await decoder.GetSoftwareBitmapAsync(
            BitmapPixelFormat.Bgra8,
            BitmapAlphaMode.Premultiplied).AsTask(ct);

        return await RecognizeSoftwareBitmapAsync(engine, bitmap, pageNumber, ct);
    }

    internal static async Task<OcrPageResult> RecognizePixelBufferAsync(PhotoPixelBuffer buffer, CancellationToken ct)
    {
        var engine = TryCreateEngine()
            ?? throw new ReaderException("Windows OCR engine is unavailable for the current OS language settings.");

        if (buffer.Width <= 0 || buffer.Height <= 0 || buffer.Bgra32.Length < buffer.Width * buffer.Height * 4)
            throw new ReaderException("Image buffer is empty.");

        using var bitmap = SoftwareBitmap.CreateCopyFromBuffer(
            buffer.Bgra32.AsBuffer(),
            BitmapPixelFormat.Bgra8,
            buffer.Width,
            buffer.Height,
            BitmapAlphaMode.Premultiplied);

        return await RecognizeSoftwareBitmapAsync(engine, bitmap, pageNumber: 1, ct);
    }

    private static async Task<OcrPageResult> RecognizeSoftwareBitmapAsync(
        OcrEngine engine,
        SoftwareBitmap bitmap,
        int pageNumber,
        CancellationToken ct)
    {
        var result = await engine.RecognizeAsync(bitmap).AsTask(ct);
        var sb = new StringBuilder();
        foreach (var line in result.Lines)
        {
            if (sb.Length > 0) sb.AppendLine();
            sb.Append(line.Text);
        }

        return new OcrPageResult(
            pageNumber,
            sb.ToString(),
            result.Lines.Count,
            engine.RecognizerLanguage?.LanguageTag ?? "en-US");
    }

    internal static async Task<OcrPageResult> RecognizeImageFileAsync(string path, CancellationToken ct)
    {
        if (string.IsNullOrWhiteSpace(path))
            throw new ReaderException("Choose an image file to run OCR.");
        var full = Path.GetFullPath(path);
        if (FileExclusionFilter.ShouldExclude(full))
            throw new ReaderException("This file is excluded by Makaw's security rules.");
        if (!File.Exists(full))
            throw new FileNotFoundException("Image file not found.", full);

        await using var fs = new FileStream(full, FileMode.Open, FileAccess.Read, FileShare.Read, 65536, FileOptions.Asynchronous);
        using var ras = fs.AsRandomAccessStream();
        return await RecognizeStreamAsync(ras, pageNumber: 1, ct);
    }

    internal static async Task<IReadOnlyList<OcrPageResult>> RecognizePdfPagesAsync(
        PdfReader reader,
        int startPage,
        int endPage,
        IProgress<(int Done, int Total)>? progress,
        CancellationToken ct)
    {
        var clampedStart = Math.Clamp(startPage, 1, reader.PageCount);
        var clampedEnd = Math.Clamp(endPage, clampedStart, reader.PageCount);
        var total = clampedEnd - clampedStart + 1;
        var results = new List<OcrPageResult>(total);

        for (var p = clampedStart; p <= clampedEnd; p++)
        {
            ct.ThrowIfCancellationRequested();
            using var rendered = await reader.RenderAsync(p, 1800, ct);
            var ocr = await RecognizeStreamAsync(rendered, p, ct);
            results.Add(ocr);
            progress?.Report((p - clampedStart + 1, total));
        }

        return results;
    }

    internal static string CombinePagesText(IReadOnlyList<OcrPageResult> pages)
    {
        if (pages.Count == 0) return "";
        if (pages.Count == 1) return pages[0].Text;
        var sb = new StringBuilder();
        foreach (var p in pages)
        {
            if (sb.Length > 0) sb.AppendLine().AppendLine();
            sb.AppendLine($"--- Page {p.PageNumber} ---");
            sb.Append(p.Text);
        }
        return sb.ToString();
    }

    internal static void ExportSearchablePdf(string outputPath, string title, IReadOnlyList<OcrPageResult> pages)
    {
        if (string.IsNullOrWhiteSpace(outputPath) || FileExclusionFilter.ShouldExclude(outputPath))
            throw new ReaderException("This export path is excluded by Makaw's security rules.");

        var blocks = new List<PdfExportBlock>();
        foreach (var p in pages)
        {
            blocks.Add(new PdfExportBlock(PdfExportBlockKind.Heading2, $"Page {p.PageNumber} (OCR · {p.LanguageTag})"));
            var lines = (p.Text ?? "").Replace("\r\n", "\n").Split('\n');
            var hadLine = false;
            foreach (var raw in lines)
            {
                var line = raw.Trim();
                if (line.Length == 0) continue;
                blocks.Add(new PdfExportBlock(PdfExportBlockKind.Paragraph, line));
                hadLine = true;
            }
            if (!hadLine)
            {
                blocks.Add(new PdfExportBlock(PdfExportBlockKind.Paragraph, "(No text detected on this page)"));
            }
        }

        SimplePdfExporter.ExportDocumentPdf(outputPath, string.IsNullOrWhiteSpace(title) ? "OCR Export" : title, blocks);
    }
}
