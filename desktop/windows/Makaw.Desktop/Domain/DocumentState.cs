using System.Security.Cryptography;
using System.Text;

namespace Makaw.Desktop.Domain;

internal sealed record FileReference(string Id, string Path)
{
    public string Title => System.IO.Path.GetFileName(Path);
    public bool IsDocx => IsDocxPath(Path);

    internal static bool IsDocxPath(string path) =>
        System.IO.Path.GetExtension(path).Equals(".docx", StringComparison.OrdinalIgnoreCase);

    internal static bool IsPdfFamilyPath(string path) =>
        System.IO.Path.GetExtension(path).ToLowerInvariant() is ".pdf" or ".pdfa" or ".pdfx" or ".pdfe" or ".pdfua" or ".ai";

    public static FileReference FromPath(string path, bool allowDocx = false)
    {
        if (!System.IO.Path.IsPathFullyQualified(path)
            || path.StartsWith(@"\\.\", StringComparison.Ordinal)
            || path.StartsWith(@"\\?\", StringComparison.Ordinal))
        {
            throw new ReaderException(allowDocx ? "Choose a PDF or DOCX using a full file path." : "Choose a PDF using a full file path.");
        }

        path = System.IO.Path.GetFullPath(path);
        if (!IsPdfFamilyPath(path) && !(allowDocx && IsDocxPath(path)))
        {
            throw new ReaderException(allowDocx ? "Choose a PDF or DOCX. Other formats are not available in this preview." :
                "Choose a PDF. This Reader proof supports PDF files.");
        }

        if (FileExclusionFilter.ShouldExclude(path))
        {
            throw new ReaderException(allowDocx ? "This file is excluded by Makaw’s privacy rules. Choose another file." :
                "This file is excluded by Makaw's privacy rules. Choose another PDF.");
        }

        var id = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(path.ToUpperInvariant())));
        return new FileReference(id, path);
    }
}

internal sealed record DocumentState(FileReference Source, string ContentHash, int Page, int PageCount, long LastOpened)
{
    // Page/PageCount are the v1 storage fields for a 1-based reading position.
    public string PositionName => Source.IsDocx ? "Section" : "Page";
    public string ResumeLabel => $"Continue on {PositionName.ToLowerInvariant()} {Page}";
    public string PageLabel => $"{PositionName} {Page} of {PageCount}";
    public string Title => Source.Title;
    public string Location => Path.GetDirectoryName(Source.Path) ?? string.Empty;
}

internal sealed record WindowState(int X, int Y, int Width, int Height, bool Maximized,
    double SidebarWidth, double InspectorWidth, bool SidebarVisible, bool InspectorVisible);

internal sealed class ReaderException(string message) : Exception(message);
