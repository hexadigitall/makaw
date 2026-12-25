namespace Makaw.Desktop.Domain;

internal readonly record struct BrowserTabAnchor(string? CommittedDestination, bool IsPrivate = false);

// A session stores tab slots, not renderer state. Blank and non-restorable addresses
// keep their position as New Tabs; private tabs do not contribute even a blank slot.
internal sealed class BrowserSession
{
    internal const int TabLimit = 8;
    internal IReadOnlyList<string?> Tabs { get; }
    internal int SelectedIndex { get; }

    private BrowserSession(string?[] tabs, int selectedIndex) =>
        (Tabs, SelectedIndex) = (Array.AsReadOnly(tabs), selectedIndex);

    internal static BrowserSession Capture(IReadOnlyList<BrowserTabAnchor> tabs, int selectedIndex)
    {
        var regular = new List<string?>();
        var selection = 0;
        for (var i = 0; i < tabs.Count && regular.Count < TabLimit; i++)
        {
            if (tabs[i].IsPrivate) continue;
            if (i == selectedIndex) selection = regular.Count;
            regular.Add(Destination(tabs[i].CommittedDestination));
        }
        return regular.Count == 0 ? new([null], 0) : new(regular.ToArray(), selection);
    }

    internal static BrowserSession? Validate(IReadOnlyList<string?> tabs, int selectedIndex)
    {
        if (tabs.Count is < 1 or > TabLimit || selectedIndex < 0 || selectedIndex >= tabs.Count) return null;
        var copy = tabs.ToArray();
        foreach (var tab in copy)
            if (tab is not null && !string.Equals(tab, Destination(tab), StringComparison.Ordinal)) return null;
        return new(copy, selectedIndex);
    }

    // The preview does not try to distinguish harmless query/fragment values from
    // tokens or other sensitive inputs. Skip the whole destination rather than
    // re-open a different URL with those components stripped.
    internal static string? Destination(string? value)
    {
        if (value is null || value.Length > BrowserAddress.MaxLength || value.IndexOfAny(['?', '#', '\\']) >= 0 ||
            value.Any(c => char.IsControl(c) || char.IsWhiteSpace(c)) ||
            !Uri.TryCreate(value, UriKind.Absolute, out var uri) || !BrowserAddress.Allows(uri)) return null;
        var authority = value.IndexOf("://", StringComparison.Ordinal) + 3;
        var path = value.IndexOf('/', authority);
        var end = path < 0 ? value.Length : path;
        // Reject even an empty explicit user-info field (https://@host/).
        if (authority < 3 || value.AsSpan(authority, end - authority).Contains('@')) return null;
        var canonical = uri.AbsoluteUri;
        return canonical.Length <= BrowserAddress.MaxLength ? canonical : null;
    }
}
