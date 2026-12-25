using Makaw.Desktop.Domain;
using Windows.Storage;

namespace Makaw.Desktop.Platform;

internal static class MusicLibrary
{
    private const int Limit = 120;

    internal static async Task<MusicCollection> ReadAsync(string root, CancellationToken token)
    {
        var listing = FolderBrowser.Read(root, root, token);
        var entryList = new List<FolderEntry>(listing.Entries);
        var partial = listing.IsPartial;

        foreach (var dir in listing.Entries.Where(r => r.IsDirectory).Take(20))
        {
            if (entryList.Count >= Limit * 3) break;
            try
            {
                var sub = FolderBrowser.Read(listing.Root, dir.Path, token);
                entryList.AddRange(sub.Entries.Where(r => !r.IsDirectory));
                partial |= sub.IsPartial;
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or NotSupportedException) { }
        }

        var candidates = entryList.Where(row => !row.IsDirectory && MusicTrack.ContentTypeFor(row.Name) is not null)
            .Take(Limit + 1).ToArray();
        var tracks = new List<MusicTrack>();
        using var metadataBudget = CancellationTokenSource.CreateLinkedTokenSource(token);
        metadataBudget.CancelAfter(TimeSpan.FromSeconds(5));
        foreach (var row in candidates.Take(Limit))
        {
            token.ThrowIfCancellationRequested();
            var fallbackTitle = Path.GetFileNameWithoutExtension(row.Name);
            if (string.IsNullOrWhiteSpace(fallbackTitle)) fallbackTitle = row.Name;
            var track = new MusicTrack(row.Path, row.Name, MusicTrack.ContentTypeFor(row.Name)!, fallbackTitle, "", null);
            if (!metadataBudget.IsCancellationRequested)
            {
                try
                {
                    using var source = LocalMusicFile.Open(listing.Root, row.Path);
                    var file = await StorageFile.GetFileFromPathAsync(row.Path).AsTask(metadataBudget.Token);
                    var tags = await file.Properties.GetMusicPropertiesAsync().AsTask(metadataBudget.Token);
                    track = track with
                    {
                        Title = string.IsNullOrWhiteSpace(tags.Title) ? track.Title : tags.Title.Trim(),
                        Artist = tags.Artist.Trim(),
                        Duration = tags.Duration > TimeSpan.Zero ? tags.Duration : null,
                        Album = tags.Album.Trim(),
                        Genre = tags.Genre.FirstOrDefault()?.Trim() ?? "",
                        Year = tags.Year,
                    };
                }
                catch (OperationCanceledException) when (!token.IsCancellationRequested) { }
                catch (Exception error) when (error is IOException or UnauthorizedAccessException or System.Runtime.InteropServices.COMException) { }
            }
            tracks.Add(track);
        }
        token.ThrowIfCancellationRequested();
        return new MusicCollection(listing.Root, tracks.OrderBy(track => track.Title, NaturalSortComparer.Instance)
            .ThenBy(track => track.FileName, NaturalSortComparer.Instance).ToArray(), partial || candidates.Length > Limit);
    }
}
