using Makaw.Desktop.Data;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;
using Windows.Storage.Streams;

namespace Makaw.Desktop.Application;

internal sealed record RenderedLocation(InMemoryRandomAccessStream? Image, DocxSection? Section,
    bool HasOmissions = false, bool SourceChanged = false) : IDisposable
{
    public void Dispose() => Image?.Dispose();
}

internal sealed class ReaderWorkspace(ReaderStateStore store, bool allowDocx) : IDisposable
{
    private PdfReader? _pdf;
    private DocxReader? _docx;

    public DocumentState? Current { get; private set; }
    public IReadOnlyList<int> Bookmarks { get; private set; } = [];

    public async Task<RenderedLocation> OpenAsync(string path, string? selectedRoot, uint width, CancellationToken cancellationToken)
    {
        PdfReader? pdf = null;
        DocxReader? docx = null;
        RenderedLocation? surface = null;
        try
        {
            if (allowDocx && FileReference.IsDocxPath(path))
                docx = await DocxReader.OpenAsync(FileReference.FromPath(path, allowDocx: true), selectedRoot, cancellationToken);
            else
            {
                if (allowDocx) _ = FileReference.FromPath(path, allowDocx: true);
                pdf = await PdfReader.OpenAsync(path, cancellationToken);
            }

            var source = docx?.Source ?? pdf!.Source;
            var hash = docx?.ContentHash ?? pdf!.ContentHash;
            var count = docx?.Content.Sections.Count ?? pdf!.PageCount;
            var previous = await Task.Run(() => store.ReadDocument(source), cancellationToken);
            var changed = previous is not null && previous.ContentHash != hash;
            var number = previous is not null && !changed ? Math.Clamp(previous.Page, 1, count) : 1;
            surface = await RenderAsync(pdf, docx, number, width, changed, cancellationToken);
            var state = new DocumentState(source, hash, number, count, Now());
            var bookmarks = await Task.Run(() =>
            {
                store.SavePosition(state);
                return store.ReadBookmarks(state);
            }, cancellationToken);

            _pdf?.Dispose();
            _pdf = pdf;
            pdf = null;
            _docx = docx;
            Current = state;
            Bookmarks = bookmarks;
            var output = surface;
            surface = null;
            return output;
        }
        finally
        {
            surface?.Dispose();
            pdf?.Dispose();
        }
    }

    public async Task<RenderedLocation> MoveToAsync(int number, uint width, CancellationToken cancellationToken)
    {
        var state = RequireDocument() with { Page = number, LastOpened = Now() };
        var surface = await RenderAsync(_pdf, _docx, number, width, false, cancellationToken);
        try
        {
            await Task.Run(() => store.SavePosition(state), cancellationToken);
            Current = state;
            return surface;
        }
        catch
        {
            surface.Dispose();
            throw;
        }
    }

    private static async Task<RenderedLocation> RenderAsync(PdfReader? pdf, DocxReader? docx, int number, uint width,
        bool sourceChanged, CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        return docx is not null
            ? new RenderedLocation(null, docx.Content.Sections[number - 1], docx.Content.HasOmissions, sourceChanged)
            : new RenderedLocation(await pdf!.RenderAsync(number, width, token), null, SourceChanged: sourceChanged);
    }

    public Task<InMemoryRandomAccessStream> RenderPageAsync(int pageNumber, uint width, CancellationToken cancellationToken)
    {
        var state = RequireDocument();
        if (_pdf is null) throw new InvalidOperationException("No PDF document is open.");
        var clamped = Math.Clamp(pageNumber, 1, state.PageCount);
        return _pdf.RenderAsync(clamped, width, cancellationToken);
    }

    public Task<int?> FindAsync(string query, int start, CancellationToken cancellationToken, bool forward = true)
    {
        _ = RequireDocument();
        return _docx is { } docx
            ? Task.Run(() => docx.Content.Find(query, start, cancellationToken, forward), cancellationToken)
            : _pdf!.FindAsync(query, start, cancellationToken, forward);
    }

    public Task<string> ReadPageTextAsync(CancellationToken cancellationToken)
        => _pdf!.ReadTextAsync(RequireDocument().Page, cancellationToken);

    public async Task<bool> ToggleBookmarkAsync(CancellationToken cancellationToken)
    {
        var state = RequireDocument();
        var add = !Bookmarks.Contains(state.Page);
        Bookmarks = await Task.Run(() =>
        {
            store.SetBookmark(state, add);
            return store.ReadBookmarks(state);
        }, cancellationToken);
        if (Bookmarks.Contains(state.Page) != add)
        {
            throw new ReaderException("The reading profile changed. Open the document again before saving a bookmark.");
        }

        return add;
    }

    public void Dispose() => _pdf?.Dispose();

    public void Close()
    {
        _pdf?.Dispose();
        _pdf = null;
        _docx = null;
        Current = null;
        Bookmarks = [];
    }

    private DocumentState RequireDocument() => Current ?? throw new InvalidOperationException("No document is open.");

    private static long Now() => DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
}
