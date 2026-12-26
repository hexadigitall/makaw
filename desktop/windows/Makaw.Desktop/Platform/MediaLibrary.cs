using System.Runtime.InteropServices;
using Makaw.Desktop.Domain;
using Windows.Storage;

namespace Makaw.Desktop.Platform;

internal static class MediaLibrary
{
    private const int VideoLimit = 100;
    private const int PhotoLimit = 150;

    internal static Task<VideoCollection> ReadVideosAsync(string root, CancellationToken token) =>
        ReadVideosUnifiedAsync(root, null, null, token);

    internal static async Task<VideoCollection> ReadVideosUnifiedAsync(
        string primaryRoot,
        IEnumerable<string>? additionalRoots,
        IEnumerable<string>? additionalFiles,
        CancellationToken token)
    {
        var listing = FolderBrowser.Read(primaryRoot, primaryRoot, token);
        var entries = new List<FolderEntry>(listing.Entries);
        var seen = new HashSet<string>(
            listing.Entries.Where(r => !r.IsDirectory).Select(r => r.Path),
            StringComparer.OrdinalIgnoreCase);
        var partial = listing.IsPartial;

        foreach (var dir in listing.Entries.Where(r => r.IsDirectory).Take(20))
        {
            if (entries.Count >= VideoLimit * 3) break;
            try
            {
                var sub = FolderBrowser.Read(listing.Root, dir.Path, token);
                foreach (var item in sub.Entries.Where(r => !r.IsDirectory))
                {
                    if (seen.Add(item.Path)) entries.Add(item);
                }
                partial |= sub.IsPartial;
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or NotSupportedException) { }
        }

        if (additionalRoots is not null)
        {
            foreach (var extra in additionalRoots)
            {
                token.ThrowIfCancellationRequested();
                if (string.IsNullOrWhiteSpace(extra) || !Directory.Exists(extra)) continue;
                try
                {
                    var normExtra = Path.GetFullPath(extra).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
                    var normPrimary = Path.GetFullPath(listing.Root).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
                    if (string.Equals(normExtra, normPrimary, StringComparison.OrdinalIgnoreCase)) continue;
                    var extraListing = FolderBrowser.Read(extra, extra, token);
                    foreach (var row in extraListing.Entries.Where(r => !r.IsDirectory && VideoItem.VideoContentTypeFor(r.Name) is not null))
                    {
                        if (seen.Add(row.Path)) entries.Add(row);
                    }
                    partial |= extraListing.IsPartial;
                }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or NotSupportedException or ArgumentException) { }
            }
        }

        if (additionalFiles is not null)
        {
            foreach (var filePath in additionalFiles)
            {
                token.ThrowIfCancellationRequested();
                if (string.IsNullOrWhiteSpace(filePath) || !File.Exists(filePath)) continue;
                if (FileExclusionFilter.ShouldExclude(filePath) || VideoItem.VideoContentTypeFor(filePath) is null) continue;
                var full = Path.GetFullPath(filePath);
                if (seen.Add(full))
                    entries.Add(new FolderEntry(full, Path.GetFileName(full), false));
            }
        }

        var candidates = entries
            .Where(row => !row.IsDirectory && VideoItem.VideoContentTypeFor(row.Name) is not null)
            .Take(VideoLimit + 1)
            .ToArray();

        var videos = new List<VideoItem>(Math.Min(candidates.Length, VideoLimit));
        foreach (var row in candidates.Take(VideoLimit))
        {
            token.ThrowIfCancellationRequested();
            var ext = Path.GetExtension(row.Name).TrimStart('.').ToUpperInvariant();
            var defaultTitle = Path.GetFileNameWithoutExtension(row.Name);
            if (string.IsNullOrWhiteSpace(defaultTitle)) defaultTitle = row.Name;

            var sizeLabel = "";
            try { sizeLabel = MediaSizeFormat.Format(new FileInfo(row.Path).Length); }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }

            videos.Add(new VideoItem(row.Path, row.Name, defaultTitle, VideoItem.VideoContentTypeFor(row.Name)!, sizeLabel, ext, null));
        }

        token.ThrowIfCancellationRequested();
        return await Task.FromResult(new VideoCollection(
            listing.Root,
            videos.OrderBy(v => v.Title, StringComparer.OrdinalIgnoreCase).ThenBy(v => v.FileName, StringComparer.Ordinal).ToArray(),
            partial || candidates.Length > VideoLimit));
    }

    internal static async Task<PhotoCollection> ReadPhotosAsync(string root, CancellationToken token)
    {
        var listing = FolderBrowser.Read(root, root, token);
        var entries = new List<FolderEntry>(listing.Entries);
        var partial = listing.IsPartial;

        foreach (var dir in listing.Entries.Where(r => r.IsDirectory).Take(20))
        {
            if (entries.Count >= PhotoLimit * 3) break;
            try
            {
                var sub = FolderBrowser.Read(listing.Root, dir.Path, token);
                entries.AddRange(sub.Entries.Where(r => !r.IsDirectory));
                partial |= sub.IsPartial;
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or NotSupportedException) { }
        }

        var candidates = entries
            .Where(row => !row.IsDirectory && PhotoItem.IsPhotoPath(row.Name))
            .Take(PhotoLimit + 1)
            .ToArray();

        var photos = new List<PhotoItem>(Math.Min(candidates.Length, PhotoLimit));
        foreach (var row in candidates.Take(PhotoLimit))
        {
            token.ThrowIfCancellationRequested();
            var ext = Path.GetExtension(row.Name).TrimStart('.').ToUpperInvariant();
            var title = Path.GetFileNameWithoutExtension(row.Name);
            if (string.IsNullOrWhiteSpace(title)) title = row.Name;

            var sizeLabel = "";
            try { sizeLabel = MediaSizeFormat.Format(new FileInfo(row.Path).Length); }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }

            photos.Add(new PhotoItem(row.Path, row.Name, title, sizeLabel, "", ext));
        }

        token.ThrowIfCancellationRequested();
        return await Task.FromResult(new PhotoCollection(
            listing.Root,
            photos.OrderBy(p => p.Title, StringComparer.OrdinalIgnoreCase).ThenBy(p => p.FileName, StringComparer.Ordinal).ToArray(),
            partial || candidates.Length > PhotoLimit));
    }
}
