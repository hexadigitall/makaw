using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

internal sealed record ProjectSearchMatch(
    string FullPath,
    string RelativePath,
    int LineNumber,
    int CharOffset,
    string PreviewLine)
{
    public string LocationLabel => $"{RelativePath}:{LineNumber}";
}

/// <summary>
/// Bounded, privacy-filtered project-wide text search for Studio Find in Files (Ctrl+Shift+F).
/// Skips build artifacts, hidden/system folders, reparse points, and FileExclusionFilter targets.
/// </summary>
internal static class ProjectSearch
{
    private const int MaxFilesScanned = 400;
    private static readonly HashSet<string> SkippedDirectories = new(StringComparer.OrdinalIgnoreCase)
    {
        ".git", "bin", "obj", "node_modules", ".dart_tool", ".vs", ".idea", "packages", "build", ".gradle"
    };

    internal static IReadOnlyList<ProjectSearchMatch> Search(
        string projectRoot,
        string query,
        CancellationToken token,
        int maxMatches = 200)
    {
        var needle = (query ?? "").Trim();
        if (needle.Length == 0 || string.IsNullOrEmpty(projectRoot) || !Directory.Exists(projectRoot))
        {
            return [];
        }

        var results = new List<ProjectSearchMatch>();
        var queue = new Queue<string>();
        queue.Enqueue(projectRoot);
        var filesScanned = 0;

        while (queue.Count > 0 && filesScanned < MaxFilesScanned && results.Count < maxMatches)
        {
            token.ThrowIfCancellationRequested();
            var dir = queue.Dequeue();

            IEnumerable<string> subDirs;
            try { subDirs = Directory.EnumerateDirectories(dir); }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { continue; }

            foreach (var sub in subDirs)
            {
                token.ThrowIfCancellationRequested();
                var name = Path.GetFileName(sub);
                if (SkippedDirectories.Contains(name) || FileExclusionFilter.ShouldExclude(name)) continue;
                try
                {
                    var attrs = File.GetAttributes(sub);
                    if ((attrs & (FileAttributes.Hidden | FileAttributes.System | FileAttributes.ReparsePoint)) != 0) continue;
                    queue.Enqueue(sub);
                }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
            }

            IEnumerable<string> files;
            try { files = Directory.EnumerateFiles(dir); }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { continue; }

            foreach (var file in files)
            {
                token.ThrowIfCancellationRequested();
                if (filesScanned >= MaxFilesScanned || results.Count >= maxMatches) break;
                if (!StudioText.Supports(file)) continue;

                try
                {
                    var info = new FileInfo(file);
                    if ((info.Attributes & (FileAttributes.Hidden | FileAttributes.System | FileAttributes.ReparsePoint | FileAttributes.Offline)) != 0)
                        continue;
                    if (info.Length <= 0 || info.Length > StudioText.ByteLimit) continue;

                    filesScanned++;
                    var bytes = File.ReadAllBytes(file);
                    var doc = StudioText.Decode(bytes);
                    var rel = Path.GetRelativePath(projectRoot, file);
                    ScanDocument(file, rel, doc.Value, needle, results, maxMatches);
                }
                catch (Exception ex) when (ex is StudioException or IOException or UnauthorizedAccessException) { }
            }
        }

        return results;
    }

    private static void ScanDocument(
        string fullPath,
        string relativePath,
        string normalizedText,
        string needle,
        List<ProjectSearchMatch> results,
        int maxMatches)
    {
        var lineStart = 0;
        var lineNumber = 1;
        while (lineStart <= normalizedText.Length && results.Count < maxMatches)
        {
            var nl = normalizedText.IndexOf('\n', lineStart);
            var lineEnd = nl < 0 ? normalizedText.Length : nl;
            var lineSpan = normalizedText.AsSpan(lineStart, lineEnd - lineStart);
            var hit = lineSpan.IndexOf(needle.AsSpan(), StringComparison.OrdinalIgnoreCase);
            if (hit >= 0)
            {
                var preview = lineSpan.Trim().ToString();
                if (preview.Length > 140) preview = preview[..140] + "…";
                results.Add(new ProjectSearchMatch(fullPath, relativePath, lineNumber, lineStart + hit, preview));
            }
            if (nl < 0) break;
            lineStart = nl + 1;
            lineNumber++;
        }
    }
}
