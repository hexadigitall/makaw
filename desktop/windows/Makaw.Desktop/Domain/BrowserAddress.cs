namespace Makaw.Desktop.Domain;

internal enum AddressError { None, Empty, Invalid, NotSupported }

internal static class BrowserAddress
{
    internal const int MaxLength = 2048;
    internal static string SearchEngineId { get; set; } = "Google";
    internal static string CustomSearchTemplate { get; set; } = "";

    internal static string GetSearchEngineLabel(string? id = null) => (id ?? SearchEngineId) switch
    {
        "DuckDuckGo" => "DuckDuckGo",
        "Bing" => "Bing",
        "Brave" => "Brave",
        "Ecosia" => "Ecosia",
        "Custom" => "Custom Search",
        _ => "Google",
    };

    internal static Uri BuildSearchUri(string query)
    {
        var encoded = Uri.EscapeDataString(query);
        if (string.Equals(SearchEngineId, "Custom", StringComparison.OrdinalIgnoreCase) &&
            !string.IsNullOrWhiteSpace(CustomSearchTemplate))
        {
            var tmpl = CustomSearchTemplate.Trim();
            var filled = tmpl.Contains("{q}", StringComparison.Ordinal)
                ? tmpl.Replace("{q}", encoded, StringComparison.Ordinal)
                : tmpl + encoded;
            if (Uri.TryCreate(filled, UriKind.Absolute, out var customUri) && Allows(customUri))
                return customUri;
        }
        var prefix = SearchEngineId switch
        {
            "DuckDuckGo" => "https://duckduckgo.com/?q=",
            "Bing" => "https://www.bing.com/search?q=",
            "Brave" => "https://search.brave.com/search?q=",
            "Ecosia" => "https://www.ecosia.org/search?q=",
            _ => "https://www.google.com/search?q=",
        };
        return new Uri(prefix + encoded);
    }

    internal static bool Allows(Uri uri) => uri.IsAbsoluteUri && uri.Host.Length > 0 &&
        string.IsNullOrEmpty(uri.UserInfo) &&
        uri.Scheme is "https" or "http";

    internal static AddressError Parse(string input, out Uri? destination)
    {
        destination = null;
        var value = input.Trim();
        if (value.Length == 0) return AddressError.Empty;
        if (input.Length > MaxLength || input.Any(char.IsControl) || value.Contains('\\') || value.StartsWith('/'))
            return AddressError.Invalid;

        // Recognize a hostname with a port before Uri can misread it as a custom scheme.
        var authority = value.Split('/', '?', '#')[0];
        var local = authority.Equals("localhost", StringComparison.OrdinalIgnoreCase) ||
            authority.StartsWith("localhost:", StringComparison.OrdinalIgnoreCase) ||
            authority == "127.0.0.1" || authority.StartsWith("127.0.0.1:", StringComparison.Ordinal) ||
            authority == "[::1]" || authority.StartsWith("[::1]:", StringComparison.Ordinal);
        var absoluteWeb = value.StartsWith("https:", StringComparison.OrdinalIgnoreCase) ||
            value.StartsWith("http:", StringComparison.OrdinalIgnoreCase);
        if (value.Any(char.IsWhiteSpace) && (absoluteWeb || value.Contains("://", StringComparison.Ordinal)))
            return AddressError.Invalid;
        if (absoluteWeb || (!value.Any(char.IsWhiteSpace) && (local || LooksLikeHost(authority))))
        {
            var candidate = absoluteWeb ? value : (local ? "http://" : "https://") + value;
            if (!Uri.TryCreate(candidate, UriKind.Absolute, out var parsed)) return AddressError.Invalid;
            if (!Allows(parsed)) return AddressError.NotSupported;
            destination = parsed;
            return AddressError.None;
        }
        if (Uri.TryCreate(value, UriKind.Absolute, out _) || (authority.Contains('@') && !value.Any(char.IsWhiteSpace)))
            return AddressError.NotSupported;

        // Search is only invoked by submitted text, never by typing in the address field.
        destination = BuildSearchUri(value);
        return AddressError.None;
    }

    private static bool LooksLikeHost(string authority)
    {
        var colon = authority.IndexOf(':');
        var host = colon < 0 ? authority : authority[..colon];
        if (colon >= 0 && !int.TryParse(authority.AsSpan(colon + 1), out _)) return false;
        return host.Contains('.') && Uri.CheckHostName(host) is UriHostNameType.Dns or UriHostNameType.IPv4;
    }
}
