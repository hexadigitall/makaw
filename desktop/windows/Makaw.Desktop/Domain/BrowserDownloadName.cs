namespace Makaw.Desktop.Domain;

internal static class BrowserDownloadName
{
    internal static string? FromSuggestedPath(string path)
    {
        // The runtime's suggested directory is never used. The website supplies at
        // most a displayable leaf name, not a location or an app command.
        var leaf = path[(Math.Max(path.LastIndexOf('\\'), path.LastIndexOf('/')) + 1)..];
        return IsAllowed(leaf) ? leaf : null;
    }

    internal static bool IsAllowed(string name)
    {
        if (name.Length is < 1 or > 128 || name != name.Trim() || name.EndsWith('.') ||
            name.Any(c => c < 32 || "<>:\"/\\|?*".Contains(c) || char.IsControl(c) ||
                char.GetUnicodeCategory(c) == System.Globalization.UnicodeCategory.Format) ||
            FileExclusionFilter.ShouldExclude(name)) return false;

        // Win32 also reserves device names followed by an extension or spaces and
        // treats the three ISO-8859-1 superscript digits as port numbers.
        return !IsDeviceName(name);
    }

    internal static bool IsDeviceName(string name)
    {
        var stem = name.Split('.')[0].TrimEnd().ToUpperInvariant();
        return stem is "CON" or "PRN" or "AUX" or "NUL" or "CONIN$" or "CONOUT$" ||
            (stem.Length == 4 && (stem.StartsWith("COM", StringComparison.Ordinal) ||
                                  stem.StartsWith("LPT", StringComparison.Ordinal)) &&
             "0123456789¹²³".Contains(stem[3]));
    }
}
