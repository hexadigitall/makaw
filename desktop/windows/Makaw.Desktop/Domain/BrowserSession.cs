namespace Makaw.Desktop.Domain;

internal readonly record struct BrowserTabAnchor(string? CommittedDestination, bool IsPrivate = false, bool IsPinned = false);

// A session stores tab slots, not renderer state. Blank and non-restorable addresses
// keep their position as New Tabs; private tabs do not contribute even a blank slot.
internal sealed class BrowserSession
{
    internal const int TabLimit = 64;
    internal IReadOnlyList<string?> Tabs { get; }
    internal int SelectedIndex { get; }
    internal IReadOnlyList<int> PinnedIndices { get; }

    private BrowserSession(string?[] tabs, int selectedIndex, int[]? pinnedIndices = null) =>
        (Tabs, SelectedIndex, PinnedIndices) = (Array.AsReadOnly(tabs), selectedIndex, Array.AsReadOnly(pinnedIndices ?? []));

    internal static BrowserSession Capture(IReadOnlyList<BrowserTabAnchor> tabs, int selectedIndex)
    {
        var regular = new List<string?>();
        var pinned = new List<int>();
        var selection = 0;
        for (var i = 0; i < tabs.Count && regular.Count < TabLimit; i++)
        {
            if (tabs[i].IsPrivate) continue;
            if (i == selectedIndex) selection = regular.Count;
            if (tabs[i].IsPinned) pinned.Add(regular.Count);
            regular.Add(Destination(tabs[i].CommittedDestination));
        }
        return regular.Count == 0 ? new([null], 0) : new(regular.ToArray(), selection, pinned.ToArray());
    }

    internal static BrowserSession? Validate(IReadOnlyList<string?> tabs, int selectedIndex, IReadOnlyList<int>? pinnedIndices = null)
    {
        if (tabs.Count is < 1 or > TabLimit || selectedIndex < 0 || selectedIndex >= tabs.Count) return null;
        var copy = tabs.ToArray();
        foreach (var tab in copy)
            if (tab is not null && !string.Equals(tab, Destination(tab), StringComparison.Ordinal)) return null;
        var validPinned = pinnedIndices is null
            ? []
            : pinnedIndices.Where(idx => idx >= 0 && idx < copy.Length).Distinct().OrderBy(idx => idx).ToArray();
        return new(copy, selectedIndex, validPinned);
    }

    // Preserve HTTPS/HTTP URLs including ?query and #fragment parameters so articles,
    // searches, and videos restore and reopen faithfully via Ctrl+Shift+T.
    internal static string? Destination(string? value)
    {
        if (value is null || value.Length > BrowserAddress.MaxLength || value.Contains('\\') ||
            value.Any(c => char.IsControl(c) || char.IsWhiteSpace(c)) ||
            !Uri.TryCreate(value, UriKind.Absolute, out var uri) || !BrowserAddress.Allows(uri)) return null;
        var authority = value.IndexOf("://", StringComparison.Ordinal) + 3;
        var path = value.IndexOfAny(['/', '?', '#'], authority);
        var end = path < 0 ? value.Length : path;
        // Reject even an empty explicit user-info field (https://@host/).
        if (authority < 3 || value.AsSpan(authority, end - authority).Contains('@')) return null;
        var canonical = uri.AbsoluteUri;
        return canonical.Length <= BrowserAddress.MaxLength ? canonical : null;
    }
}
