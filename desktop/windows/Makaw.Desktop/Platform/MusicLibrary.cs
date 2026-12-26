using Makaw.Desktop.Domain;
using Windows.Storage;

namespace Makaw.Desktop.Platform;

internal static class MusicLibrary
{
    private const int Limit = 400;

    internal static Task<MusicCollection> ReadAsync(string root, CancellationToken token) =>
        ReadUnifiedAsync(root, additionalRoots: null, additionalFiles: null, token);

    private static async Task<MusicTrack> EnrichMetadataAsync(
        MusicTrack track,
        string owningRoot,
        CancellationToken metadataToken,
        CancellationToken callerToken)
    {
        try
        {
            using var source = LocalMusicFile.Open(owningRoot, track.Path);
            var file = await StorageFile.GetFileFromPathAsync(track.Path).AsTask(metadataToken);
            var tags = await file.Properties.GetMusicPropertiesAsync().AsTask(metadataToken);
            return track with
            {
                Title = string.IsNullOrWhiteSpace(tags.Title) ? track.Title : tags.Title.Trim(),
                Artist = tags.Artist.Trim(),
                Duration = tags.Duration > TimeSpan.Zero ? tags.Duration : null,
                Album = tags.Album.Trim(),
                Genre = tags.Genre.FirstOrDefault()?.Trim() ?? "",
                Year = tags.Year,
            };
        }
        catch (OperationCanceledException) when (!callerToken.IsCancellationRequested) { return track; }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or System.Runtime.InteropServices.COMException) { return track; }
    }

    internal static async Task<MusicTrack?> ReadSingleTrackAsync(string path, string allowedRoot, CancellationToken token)
    {
        if (string.IsNullOrWhiteSpace(path) || !File.Exists(path)) return null;
        token.ThrowIfCancellationRequested();
        var fileName = Path.GetFileName(path);
        var mime = MusicTrack.ContentTypeFor(fileName);
        if (mime is null)
        {
            var sniffed = EchoAudioSniffer.SniffFile(path);
            mime = sniffed is not EchoAudioContainer.Unknown ? EchoAudioSniffer.MimeFor(sniffed) : null;
        }
        if (mime is null) return null;

        var fallbackTitle = Path.GetFileNameWithoutExtension(fileName);
        if (string.IsNullOrWhiteSpace(fallbackTitle)) fallbackTitle = fileName;
        var track = new MusicTrack(path, fileName, mime, fallbackTitle, "", null);
        return await EnrichMetadataAsync(track, allowedRoot, token, token);
    }

    internal static async Task<MusicCollection> ReadUnifiedAsync(
        string primaryRoot,
        IEnumerable<string>? additionalRoots,
        IEnumerable<string>? additionalFiles,
        CancellationToken token)
    {
        var listing = FolderBrowser.Read(primaryRoot, primaryRoot, token);
        var entryList = new List<(FolderEntry Entry, string OwningRoot)>(listing.Entries.Count);
        foreach (var row in listing.Entries) entryList.Add((row, listing.Root));
        var partial = listing.IsPartial;

        foreach (var dir in listing.Entries.Where(r => r.IsDirectory).Take(20))
        {
            if (entryList.Count >= Limit * 3) break;
            try
            {
                var sub = FolderBrowser.Read(listing.Root, dir.Path, token);
                foreach (var row in sub.Entries)
                {
                    if (!row.IsDirectory) entryList.Add((row, listing.Root));
                }
                partial |= sub.IsPartial;
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or NotSupportedException) { }
        }

        if (additionalRoots is not null)
        {
            foreach (var extra in additionalRoots)
            {
                if (string.IsNullOrWhiteSpace(extra) || !Directory.Exists(extra)) continue;
                try
                {
                    var fullExtra = Path.GetFullPath(extra);
                    if (string.Equals(fullExtra, Path.GetFullPath(listing.Root), StringComparison.OrdinalIgnoreCase)) continue;
                    var extraListing = FolderBrowser.Read(fullExtra, fullExtra, token);
                    foreach (var row in extraListing.Entries)
                    {
                        if (!row.IsDirectory) entryList.Add((row, extraListing.Root));
                    }
                    partial |= extraListing.IsPartial;
                }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or NotSupportedException or ArgumentException) { }
            }
        }

        var seenPaths = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var candidates = new List<(FolderEntry Entry, string OwningRoot)>();
        void TryAddCandidate(FolderEntry row, string owningRoot)
        {
            if (row.IsDirectory || MusicTrack.ContentTypeFor(row.Name) is null) return;
            if (FileExclusionFilter.ShouldExclude(row.Path)) return;
            try
            {
                var normalized = Path.GetFullPath(row.Path);
                if (seenPaths.Add(normalized)) candidates.Add((row, owningRoot));
            }
            catch (Exception ex) when (ex is ArgumentException or NotSupportedException or PathTooLongException) { }
        }

        foreach (var item in entryList) TryAddCandidate(item.Entry, item.OwningRoot);

        if (additionalFiles is not null)
        {
            foreach (var filePath in additionalFiles)
            {
                if (string.IsNullOrWhiteSpace(filePath) || !File.Exists(filePath)) continue;
                var dir = Path.GetDirectoryName(filePath);
                if (string.IsNullOrEmpty(dir)) continue;
                TryAddCandidate(new FolderEntry(filePath, Path.GetFileName(filePath), false), dir);
            }
        }

        var tracks = new List<MusicTrack>();
        using var metadataBudget = CancellationTokenSource.CreateLinkedTokenSource(token);
        metadataBudget.CancelAfter(TimeSpan.FromSeconds(5));
        foreach (var (row, owningRoot) in candidates.Take(Limit))
        {
            token.ThrowIfCancellationRequested();
            var fallbackTitle = Path.GetFileNameWithoutExtension(row.Name);
            if (string.IsNullOrWhiteSpace(fallbackTitle)) fallbackTitle = row.Name;
            var track = new MusicTrack(row.Path, row.Name, MusicTrack.ContentTypeFor(row.Name)!, fallbackTitle, "", null);
            if (!metadataBudget.IsCancellationRequested)
            {
                track = await EnrichMetadataAsync(track, owningRoot, metadataBudget.Token, token);
            }
            tracks.Add(track);
        }
        token.ThrowIfCancellationRequested();
        return new MusicCollection(listing.Root, tracks.OrderBy(track => track.Title, NaturalSortComparer.Instance)
            .ThenBy(track => track.FileName, NaturalSortComparer.Instance).ToArray(), partial || candidates.Count > Limit);
    }
}
