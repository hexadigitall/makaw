using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

internal sealed record FolderEntry(string Path, string Name, bool IsDirectory)
{
    public bool IsDocx => !IsDirectory && System.IO.Path.GetExtension(Name).Equals(".docx", StringComparison.OrdinalIgnoreCase);
    public bool IsPdf => !IsDirectory && System.IO.Path.GetExtension(Name).Equals(".pdf", StringComparison.OrdinalIgnoreCase);
    public bool CanOpen(bool allowDocx) => IsDirectory || IsPdf || (allowDocx && IsDocx);
    public string Kind { get; init; } = IsDirectory ? "Folder" :
        System.IO.Path.GetExtension(Name).Equals(".pdf", StringComparison.OrdinalIgnoreCase) ? "PDF" : "Other file";
}

internal sealed record FolderListing(string Root, string Path, IReadOnlyList<FolderEntry> Entries, bool IsPartial)
{
    public string? Parent => string.Equals(Path, Root, StringComparison.OrdinalIgnoreCase)
        ? null : Directory.GetParent(Path)?.FullName;
}

// Read-only WD2 pilot: no indexing, mount traversal, writes, or persisted folder listing.
internal static class FolderBrowser
{
    internal const int EntryLimit = 1000;
    private const int InspectionLimit = 5000;
    private const FileAttributes Unlisted = FileAttributes.Hidden | FileAttributes.System | FileAttributes.ReparsePoint;

    internal static FolderListing Read(string selectedRoot, string folder, CancellationToken cancellationToken, bool allowDocx = false)
    {
        cancellationToken.ThrowIfCancellationRequested();
        var (root, current) = ResolveFolder(selectedRoot, folder);
        var rows = new List<FolderEntry>();
        var count = 0;
        var partial = false;
        var options = new EnumerationOptions { AttributesToSkip = 0, IgnoreInaccessible = false };
        foreach (var entry in current.EnumerateFileSystemInfos("*", options))
        {
            cancellationToken.ThrowIfCancellationRequested();
            if (++count > InspectionLimit || rows.Count == EntryLimit)
            {
                partial = true;
                break;
            }

            var directory = (entry.Attributes & FileAttributes.Directory) != 0;
            if (IsListed(entry.Name, entry.Attributes))
            {
                var row = new FolderEntry(entry.FullName, entry.Name, directory);
                rows.Add(allowDocx && row.IsDocx ? row with { Kind = "DOCX" } : row);
            }
        }

        return new FolderListing(root, current.FullName, rows.OrderByDescending(row => row.IsDirectory)
            .ThenBy(row => row.Name, NaturalSortComparer.Instance).ThenBy(row => row.Name, StringComparer.Ordinal).ToArray(), partial);
    }

    internal static void CheckPdf(string selectedRoot, FolderEntry entry)
    {
        if (!entry.IsPdf)
        {
            throw new NotSupportedException();
        }

        CheckFile(selectedRoot, entry.Path);
    }

    internal static void CheckFile(string selectedRoot, string path)
    {
        _ = ResolveFolder(selectedRoot, Path.GetDirectoryName(path) ?? throw new NotSupportedException());
        var attributes = File.GetAttributes(path);
        if ((attributes & FileAttributes.Directory) != 0 || !IsListed(Path.GetFileName(path), attributes))
        {
            throw new UnauthorizedAccessException();
        }
    }

    private static bool IsListed(string name, FileAttributes attributes) =>
        (attributes & Unlisted) == 0 && !FileExclusionFilter.ShouldExclude(name);

    private static (string Root, DirectoryInfo Folder) ResolveFolder(string selectedRoot, string path)
    {
        if (!Path.IsPathFullyQualified(selectedRoot) || !Path.IsPathFullyQualified(path))
        {
            throw new NotSupportedException();
        }

        var root = Path.TrimEndingDirectorySeparator(Path.GetFullPath(selectedRoot));
        var current = Path.TrimEndingDirectorySeparator(Path.GetFullPath(path));
        var volume = Path.GetPathRoot(root);
        if (volume is not { Length: 3 } || !char.IsAsciiLetter(volume[0]) || volume[1] != ':' ||
            new DriveInfo(volume).DriveType is not (DriveType.Fixed or DriveType.Removable or DriveType.CDRom or DriveType.Ram))
        {
            throw new NotSupportedException();
        }

        var relative = Path.GetRelativePath(root, current);
        if (Path.IsPathRooted(relative) || relative == ".." || relative.StartsWith($"..{Path.DirectorySeparatorChar}", StringComparison.Ordinal))
        {
            throw new UnauthorizedAccessException();
        }

        // Check before enumeration/open as well as when listing, because the user may have moved an item.
        // This path-based pilot cannot promise race-proof file identity; WD2 must add handle-based revalidation.
        var info = new DirectoryInfo(current);
        for (DirectoryInfo? component = info; component is not null; component = component.Parent)
        {
            var attributes = File.GetAttributes(component.FullName);
            if ((attributes & FileAttributes.Directory) == 0 ||
                (component.Parent is not null && !IsListed(component.Name, attributes)))
            {
                throw new UnauthorizedAccessException();
            }

        }

        return (root, info);
    }
}
