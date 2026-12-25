using System.Security.Cryptography;
using Makaw.Desktop.Domain;
using UglyToad.PdfPig.DocumentLayoutAnalysis.TextExtractor;
using Windows.Graphics.Imaging;
using Windows.Storage.Streams;
using NativePdf = Windows.Data.Pdf;
using TextPdf = UglyToad.PdfPig.PdfDocument;

namespace Makaw.Desktop.Platform;

internal sealed class PdfReader : IDisposable
{
    private readonly FileStream _sourceHandle;
    private readonly IRandomAccessStream _randomAccess;
    private readonly NativePdf.PdfDocument _document;

    private PdfReader(FileReference source, string contentHash, FileStream sourceHandle,
        IRandomAccessStream randomAccess, NativePdf.PdfDocument document)
    {
        Source = source;
        ContentHash = contentHash;
        _sourceHandle = sourceHandle;
        _randomAccess = randomAccess;
        _document = document;
    }

    public FileReference Source { get; }
    public string ContentHash { get; }
    public int PageCount => checked((int)_document.PageCount);

    public static async Task<PdfReader> OpenAsync(string path, CancellationToken cancellationToken)
    {
        var source = FileReference.FromPath(path);
        var attributes = File.GetAttributes(source.Path);
        if ((attributes & (FileAttributes.Hidden | FileAttributes.System)) != 0)
        {
            throw new ReaderException("This file is excluded by Makaw's privacy rules. Choose another PDF.");
        }

        // Keep the same read-only source valid while the native renderer and text parser use it.
        var stream = new FileStream(source.Path, FileMode.Open, FileAccess.Read, FileShare.Read,
            bufferSize: 64 * 1024, FileOptions.Asynchronous);
        IRandomAccessStream? randomAccess = null;
        try
        {
            var hash = Convert.ToHexString(await SHA256.HashDataAsync(stream, cancellationToken));
            stream.Position = 0;
            randomAccess = stream.AsRandomAccessStream();
            var document = await NativePdf.PdfDocument.LoadFromStreamAsync(randomAccess).AsTask(cancellationToken);
            if (document.PageCount == 0)
            {
                throw new ReaderException("This PDF does not contain any readable pages.");
            }

            return new PdfReader(source, hash, stream, randomAccess, document);
        }
        catch
        {
            randomAccess?.Dispose();
            stream.Dispose();
            throw;
        }
    }

    public async Task<InMemoryRandomAccessStream> RenderAsync(int number, uint pixelWidth,
        CancellationToken cancellationToken)
    {
        using var page = _document.GetPage(checked((uint)(number - 1)));
        var stream = new InMemoryRandomAccessStream();
        try
        {
            // Bound both dimensions, including unusually tall pages, before raster allocation.
            var width = Math.Min(pixelWidth, 2400 * page.Size.Width / page.Size.Height);
            await page.RenderToStreamAsync(stream, new NativePdf.PdfPageRenderOptions
            {
                DestinationWidth = (uint)Math.Clamp(width, 1, 2400),
                BitmapEncoderId = BitmapEncoder.PngEncoderId,
            }).AsTask(cancellationToken);
            stream.Seek(0);
            return stream;
        }
        catch
        {
            stream.Dispose();
            throw;
        }
    }

    public Task<int?> FindAsync(string query, int startPage, CancellationToken cancellationToken, bool forward = true)
        => Task.Run<int?>(() =>
        {
            using var text = TextPdf.Open(Source.Path);
            var count = Math.Min(text.NumberOfPages, PageCount);
            if (count <= 0) return null;
            var phrase = NormalizeWhitespace(query);
            for (var offset = 0; offset < count; offset++)
            {
                cancellationToken.ThrowIfCancellationRequested();
                var number = forward
                    ? (startPage - 1 + offset) % count + 1
                    : ((startPage - 1 - offset) % count + count) % count + 1;
                var pageText = NormalizeWhitespace(ContentOrderTextExtractor.GetText(text.GetPage(number)));
                if (pageText.Contains(phrase, StringComparison.OrdinalIgnoreCase))
                {
                    return number;
                }
            }

            return null;
        }, cancellationToken);

    public Task<string> ReadTextAsync(int number, CancellationToken cancellationToken)
        => Task.Run(() =>
        {
            using var text = TextPdf.Open(Source.Path);
            cancellationToken.ThrowIfCancellationRequested();
            return ContentOrderTextExtractor.GetText(text.GetPage(number));
        }, cancellationToken);

    public void Dispose()
    {
        _randomAccess.Dispose();
        _sourceHandle.Dispose();
    }

    private static string NormalizeWhitespace(string value)
        => string.Join(' ', value.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));
}
