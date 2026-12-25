using System.Globalization;
using Makaw.Desktop.Domain;
using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Xml;
using System.Xml.Linq;

namespace Makaw.Desktop.Platform;

/// <summary>
/// Compass Discover news feed category (Android `NewsCategory` parity).
/// TapCount drives personalization ordering.
/// </summary>
internal sealed class NewsCategory
{
    public required string Name { get; init; }
    public required string FeedUrl { get; init; }
    public string Icon { get; init; } = "newspaper";
    public int TapCount { get; set; }
}

/// <summary>One cached Discover article card (Android FeedCard parity).</summary>
internal sealed record NewsFeedItem(
    string Id,
    string Title,
    string Url,
    string? Summary,
    string? ImageUrl,
    string Category,
    string Source,
    DateTimeOffset? PubDate,
    DateTimeOffset FetchedAt)
{
    public DateTimeOffset SortTime => PubDate ?? FetchedAt;
}

/// <summary>Primitive parsed feed entry (no XML types leak across awaits).</summary>
internal sealed record ParsedFeedItem(
    string Title,
    string Link,
    string? Description,
    string? PubDateRaw,
    string? ImageUrl);

/// <summary>Persisted Discover cache (cards + ETags + taps + hidden ids).
/// Windows equivalent of Android's SQLite `makaw_feed.db`: a single atomic
/// JSON store under the per-user profile, guarded by FileExclusionFilter.</summary>
internal sealed class NewsFeedStoreData
{
    public Dictionary<string, string> Etags { get; set; } = new(StringComparer.OrdinalIgnoreCase);
    public Dictionary<string, int> Taps { get; set; } = new(StringComparer.OrdinalIgnoreCase);
    public List<NewsFeedItem> Cards { get; set; } = [];
    public HashSet<string> HiddenIds { get; set; } = new(StringComparer.OrdinalIgnoreCase);
}

/// <summary>
/// Offline-cached RSS/Atom Discover news feed for the Compass New Tab Page
/// (WD-PARITY-NEWSDISCOVER). Cache-first reads with zero network latency,
/// ETag conditional revalidation (30 min), 24 h card TTL, country feeds,
/// category tap personalization, and publisher-diversified buckets —
/// mirroring Android `news_feed_service.dart` + `discover_news_feed_widget.dart`.
/// </summary>
internal sealed class NewsFeedService : IDisposable
{
    internal static readonly TimeSpan CacheDuration = TimeSpan.FromMinutes(30);
    internal static readonly TimeSpan CardTtl = TimeSpan.FromHours(24);
    internal static readonly TimeSpan StaleAfter = TimeSpan.FromHours(1);
    private const int BatchSize = 5;

    private static readonly JsonSerializerOptions JsonOptions = new() { PropertyNameCaseInsensitive = true };
    private static readonly UTF8Encoding Utf8NoBom = new(encoderShouldEmitUTF8Identifier: false);

    private readonly string _profilePath;
    private readonly HttpClient _http;
    private readonly bool _ownsHttp;
    private readonly List<NewsCategory> _categories;
    private readonly Dictionary<string, DateTimeOffset> _lastFetch = new(StringComparer.OrdinalIgnoreCase);
    private NewsFeedStoreData _store = new();
    private bool _loaded;

    internal NewsFeedService(string profilePath, HttpClient? http = null)
    {
        _profilePath = profilePath ?? "";
        _http = http ?? new HttpClient { Timeout = TimeSpan.FromSeconds(15) };
        _ownsHttp = http is null;
        _http.DefaultRequestHeaders.UserAgent.TryParseAdd("MakawBrowser/1.0");
        _categories = BuildCategories();
    }

    internal IReadOnlyList<NewsCategory> Categories => _categories;

    internal string StorePath => Path.Combine(_profilePath, "news-feed-cache.json");

    internal void LoadCache()
    {
        _loaded = true;
        _categories.ForEach(c =>
        {
            if (_store.Taps.TryGetValue(c.Name, out var taps)) c.TapCount = taps;
        });
        try
        {
            if (string.IsNullOrWhiteSpace(_profilePath)) return;
            var path = StorePath;
            if (!File.Exists(path)) return;
            var parsed = JsonSerializer.Deserialize<NewsFeedStoreData>(File.ReadAllText(path, Encoding.UTF8), JsonOptions);
            if (parsed is null) return;
            _store = parsed;
            _store.Etags ??= new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            _store.Taps ??= new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
            _store.Cards ??= [];
            _store.HiddenIds ??= new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (var c in _categories)
            {
                if (_store.Taps.TryGetValue(c.Name, out var taps)) c.TapCount = taps;
            }
            // Drop expired cards on load (Android _deleteExpiredCards).
            var cutoff = DateTimeOffset.UtcNow - CardTtl;
            _store.Cards.RemoveAll(c => c.FetchedAt < cutoff);
        }
        catch
        {
            _store = new NewsFeedStoreData();
        }
    }

    private void EnsureLoaded()
    {
        if (!_loaded) LoadCache();
    }

    internal void SaveCache()
    {
        EnsureLoaded();
        if (string.IsNullOrWhiteSpace(_profilePath)) return;
        try
        {
            var path = StorePath;
            if (FileExclusionFilter.ShouldExclude(path)) return;
            Directory.CreateDirectory(_profilePath);
            var tmp = path + ".tmp";
            File.WriteAllText(tmp, JsonSerializer.Serialize(_store, JsonOptions), Utf8NoBom);
            File.Move(tmp, path, overwrite: true);
        }
        catch { }
    }

    internal IReadOnlyList<NewsCategory> GetOrderedCategories()
    {
        EnsureLoaded();
        return _categories.OrderByDescending(c => c.TapCount).ToList();
    }

    internal void RecordTap(string categoryName)
    {
        EnsureLoaded();
        foreach (var c in _categories)
        {
            if (!string.Equals(c.Name, categoryName, StringComparison.OrdinalIgnoreCase)) continue;
            c.TapCount++;
            _store.Taps[c.Name] = c.TapCount;
            SaveCache();
            return;
        }
    }

    internal List<NewsFeedItem> AllCachedCards()
    {
        EnsureLoaded();
        var cutoff = DateTimeOffset.UtcNow - CardTtl;
        return _store.Cards
            .Where(c => c.FetchedAt >= cutoff && !_store.HiddenIds.Contains(c.Id) &&
                        !string.Equals(c.Title, "Untitled", StringComparison.OrdinalIgnoreCase) &&
                        !string.IsNullOrWhiteSpace(c.Url))
            .OrderByDescending(c => c.SortTime)
            .ToList();
    }

    internal List<NewsFeedItem> CachedCards(string categoryName) =>
        AllCachedCards().Where(c => string.Equals(c.Category, categoryName, StringComparison.OrdinalIgnoreCase)).ToList();

    internal DateTimeOffset? NewestCachedTime()
    {
        var all = AllCachedCards();
        return all.Count == 0 ? null : all.Max(c => c.SortTime);
    }

    internal bool IsStale()
    {
        var newest = NewestCachedTime();
        return newest is null || DateTimeOffset.UtcNow - newest.Value > StaleAfter;
    }

    internal List<NewsFeedItem> GetCardsForBucket(string bucket, int limit = 24)
    {
        var filtered = AllCachedCards()
            .Where(c => bucket == "all" || MatchesBucket(c.Category, bucket))
            .ToList();
        return Diversify(filtered, limit);
    }

    internal static bool MatchesBucket(string category, string bucket)
    {
        var lower = (category ?? "").ToLowerInvariant();
        switch (bucket)
        {
            case "tech":
                foreach (var k in new[] { "technology", "techcrunch", "verge", "wired", "ars", "cnet", "ai", "security", "space", "startup", "gaming" })
                {
                    if (lower.Contains(k, StringComparison.Ordinal)) return true;
                }
                return lower.Contains("code", StringComparison.Ordinal);
            case "business":
                return new[] { "business", "bloomberg", "forbes", "finance", "investopedia", "startup" }.Any(k => lower.Contains(k, StringComparison.Ordinal));
            case "science":
                return new[] { "science", "nature", "scientist", "space", "nasa", "environment" }.Any(k => lower.Contains(k, StringComparison.Ordinal));
            case "world":
                return new[] { "top stories", "world", "us news", "politics", "health", "entertainment", "travel", "environment", "lifestyle" }.Any(k => lower.Contains(k, StringComparison.Ordinal));
            default:
                return true;
        }
    }

    /// <summary>Publisher diversity: never let one host dominate the feed
    /// (max 4 total per host, max 2 consecutive).</summary>
    internal static List<NewsFeedItem> Diversify(IReadOnlyList<NewsFeedItem> cards, int limit = 24)
    {
        var outList = new List<NewsFeedItem>();
        var hostCounts = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
        var window = new List<string?>();
        foreach (var card in cards)
        {
            var host = Uri.TryCreate(card.Url, UriKind.Absolute, out var uri) && !string.IsNullOrEmpty(uri.Host)
                ? uri.Host : card.Source;
            hostCounts.TryGetValue(host, out var total);
            if (total >= 4) continue;
            if (window.Count(w => string.Equals(w, host, StringComparison.OrdinalIgnoreCase)) >= 2) continue;
            outList.Add(card);
            hostCounts[host] = total + 1;
            window.Add(host);
            if (window.Count > 2) window.RemoveAt(0);
            if (outList.Count >= limit) break;
        }
        return outList;
    }

    internal async Task RefreshCategoryAsync(string categoryName, CancellationToken ct, bool force = false)
    {
        EnsureLoaded();
        var cat = _categories.FirstOrDefault(c => string.Equals(c.Name, categoryName, StringComparison.OrdinalIgnoreCase));
        if (cat is null) return;
        if (!force && _lastFetch.TryGetValue(categoryName, out var last) && DateTimeOffset.UtcNow - last < CacheDuration)
            return;
        try
        {
            using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct);
            linked.CancelAfter(TimeSpan.FromSeconds(8));
            using var req = new HttpRequestMessage(HttpMethod.Get, cat.FeedUrl);
            req.Headers.UserAgent.TryParseAdd("MakawBrowser/1.0");
            if (_store.Etags.TryGetValue(cat.FeedUrl, out var etag) && !string.IsNullOrEmpty(etag))
                req.Headers.TryAddWithoutValidation("If-None-Match", etag);
            using var resp = await _http.SendAsync(req, linked.Token);
            if (resp.StatusCode == HttpStatusCode.NotModified)
            {
                _lastFetch[categoryName] = DateTimeOffset.UtcNow;
                return;
            }
            if (!resp.IsSuccessStatusCode) return;
            if (resp.Headers.ETag?.Tag is { Length: > 0 } newEtag)
            {
                _store.Etags[cat.FeedUrl] = newEtag;
            }
            else if (resp.Headers.TryGetValues("ETag", out var etagValues) && etagValues.FirstOrDefault() is { Length: > 0 } rawEtag)
            {
                _store.Etags[cat.FeedUrl] = rawEtag;
            }
            var body = await resp.Content.ReadAsStringAsync(linked.Token);
            var rawItems = ParseFeedItems(body);
            var now = DateTimeOffset.UtcNow;
            var existingIds = new HashSet<string>(
                _store.Cards.Where(c => string.Equals(c.Category, categoryName, StringComparison.OrdinalIgnoreCase)).Select(c => c.Id),
                StringComparer.OrdinalIgnoreCase);
            var newCards = new List<NewsFeedItem>();
            foreach (var raw in rawItems)
            {
                if (string.IsNullOrWhiteSpace(raw.Title) || string.IsNullOrWhiteSpace(raw.Link)) continue;
                var cardId = GenerateId(raw.Link, categoryName, raw.Title);
                if (existingIds.Contains(cardId) || _store.HiddenIds.Contains(cardId)) continue;
                existingIds.Add(cardId);
                newCards.Add(new NewsFeedItem(
                    cardId,
                    raw.Title.Trim(),
                    raw.Link.Trim(),
                    raw.Description,
                    raw.ImageUrl,
                    categoryName,
                    categoryName,
                    ParseFeedDate(raw.PubDateRaw),
                    now));
            }
            if (newCards.Count > 0)
            {
                // Android inserts new cards at the head of the category cache.
                _store.Cards.InsertRange(0, newCards);
                var cutoff = now - CardTtl;
                _store.Cards.RemoveAll(c => c.FetchedAt < cutoff);
                SaveCache();
            }
            else if (resp.Headers.ETag is not null)
            {
                SaveCache();
            }
            _lastFetch[categoryName] = now;
        }
        catch { }
    }

    internal async Task RefreshAllAsync(CancellationToken ct, bool force = false, Action? onProgress = null)
    {
        EnsureLoaded();
        if (force) _lastFetch.Clear();
        var ordered = GetOrderedCategories();
        for (var i = 0; i < ordered.Count; i += BatchSize)
        {
            var batch = ordered.Skip(i).Take(BatchSize).ToList();
            try
            {
                await Task.WhenAll(batch.Select(c => RefreshCategoryAsync(c.Name, ct, force)));
            }
            catch { }
            // Progressive rendering: the UI re-renders after each batch so
            // first stories appear within seconds instead of after all
            // ~39 feeds (some slow) have been attempted.
            try { onProgress?.Invoke(); } catch { }
            if (ct.IsCancellationRequested) return;
        }
        SaveCache();
    }

    internal void HideCard(string cardId)
    {
        EnsureLoaded();
        if (!string.IsNullOrWhiteSpace(cardId)) _store.HiddenIds.Add(cardId);
        _store.Cards.RemoveAll(c => string.Equals(c.Id, cardId, StringComparison.OrdinalIgnoreCase));
        SaveCache();
    }

    internal static string GenerateId(string url, string category, string title)
    {
        var bytes = SHA256.HashData(Encoding.UTF8.GetBytes($"{url}|{category}|{title}"));
        return Convert.ToHexString(bytes)[..24].ToLowerInvariant();
    }

    internal static string FormatTimeAgo(DateTimeOffset? date)
    {
        if (date is null) return "";
        var diff = DateTimeOffset.UtcNow - date.Value;
        if (diff.TotalMinutes < 1) return "now";
        if (diff.TotalMinutes < 60) return $"{(int)diff.TotalMinutes}m ago";
        if (diff.TotalHours < 24) return $"{(int)diff.TotalHours}h ago";
        return $"{(int)diff.TotalDays}d ago";
    }

    internal static DateTimeOffset? ParseFeedDate(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw)) return null;
        var text = raw.Trim();
        string[] formats =
        [
            "r", // RFC1123
            "ddd, dd MMM yyyy HH:mm:ss zzz",
            "ddd, dd MMM yyyy HH:mm:ss",
            "yyyy-MM-ddTHH:mm:sszzz",
            "yyyy-MM-ddTHH:mm:ssZ",
            "yyyy-MM-ddTHH:mm:ss.fffzzz",
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd",
        ];
        foreach (var fmt in formats)
        {
            if (DateTimeOffset.TryParseExact(text, fmt, CultureInfo.InvariantCulture,
                    DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal, out var parsed))
                return parsed;
        }
        return DateTimeOffset.TryParse(text, CultureInfo.InvariantCulture,
            DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal, out var fallback)
            ? fallback : null;
    }

    /// <summary>Parses an RSS/Atom XML body into primitive entries. XXE-safe:
    /// DTD processing is prohibited before parsing.</summary>
    internal static List<ParsedFeedItem> ParseFeedItems(string body)
    {
        var outList = new List<ParsedFeedItem>();
        if (string.IsNullOrWhiteSpace(body)) return outList;
        try
        {
            var settings = new XmlReaderSettings
            {
                DtdProcessing = DtdProcessing.Prohibit,
                XmlResolver = null,
                IgnoreWhitespace = true,
            };
            XDocument doc;
            using (var stringReader = new StringReader(body.Trim()))
            using (var xmlReader = XmlReader.Create(stringReader, settings))
            {
                doc = XDocument.Load(xmlReader);
            }
            var root = doc.Root;
            if (root is null) return outList;
            var items = new List<XElement>();
            if (string.Equals(root.Name.LocalName, "rss", StringComparison.OrdinalIgnoreCase))
            {
                items.AddRange(root.Descendants().Where(e => e.Name.LocalName == "item"));
            }
            else if (string.Equals(root.Name.LocalName, "feed", StringComparison.OrdinalIgnoreCase))
            {
                items.AddRange(root.Descendants().Where(e => e.Name.LocalName == "entry"));
            }
            else
            {
                items.AddRange(root.Descendants().Where(e => e.Name.LocalName == "item"));
                items.AddRange(root.Descendants().Where(e => e.Name.LocalName == "entry"));
            }
            foreach (var item in items)
            {
                var title = ChildText(item, "title")?.Trim() ?? "";
                var link = ChildLink(item);
                if (string.IsNullOrWhiteSpace(title) || string.IsNullOrWhiteSpace(link)) continue;
                var description = ChildText(item, "description") ?? ChildText(item, "summary") ?? ChildText(item, "content");
                var pubDate = ChildText(item, "pubDate") ?? ChildText(item, "published") ?? ChildText(item, "updated");
                var imageUrl = ChildImage(item, description);
                outList.Add(new ParsedFeedItem(title, link, string.IsNullOrWhiteSpace(description) ? null : StripHtml(description), pubDate, imageUrl));
            }
        }
        catch { }
        return outList;
    }

    private static string? ChildText(XElement parent, string localName) =>
        parent.Elements().FirstOrDefault(e => string.Equals(e.Name.LocalName, localName, StringComparison.OrdinalIgnoreCase))?.Value;

    private static string ChildLink(XElement item)
    {
        foreach (var child in item.Elements())
        {
            if (!string.Equals(child.Name.LocalName, "link", StringComparison.OrdinalIgnoreCase)) continue;
            var rel = child.Attribute("rel")?.Value;
            if (rel is not null && !string.Equals(rel, "alternate", StringComparison.OrdinalIgnoreCase)) continue;
            var href = child.Attribute("href")?.Value;
            if (!string.IsNullOrWhiteSpace(href)) return href.Trim();
            var text = child.Value?.Trim();
            if (!string.IsNullOrWhiteSpace(text)) return text;
        }
        return "";
    }

    private static string? ChildImage(XElement item, string? description)
    {
        // Pass 1: media-namespaced content/thumbnail (media:content,
        // media:thumbnail — the MRSS namespace URI itself contains "mrss",
        // not "media", so accept both). Pass 2: any namespaced
        // content/thumbnail carrying a url attribute.
        for (var pass = 0; pass < 2; pass++)
        {
            foreach (var e in item.Descendants())
            {
                if (!string.Equals(e.Name.LocalName, "content", StringComparison.OrdinalIgnoreCase) &&
                    !string.Equals(e.Name.LocalName, "thumbnail", StringComparison.OrdinalIgnoreCase))
                    continue;
                var ns = e.Name.NamespaceName ?? "";
                var isMediaNs = ns.Contains("media", StringComparison.OrdinalIgnoreCase) ||
                                ns.Contains("mrss", StringComparison.OrdinalIgnoreCase) ||
                                ns.Contains("yahoo", StringComparison.OrdinalIgnoreCase);
                if (pass == 0 && !isMediaNs) continue;
                if (pass == 1 && (isMediaNs || ns.Length == 0)) continue;
                var url = e.Attribute("url")?.Value;
                if (!string.IsNullOrWhiteSpace(url)) return AbsolutizeUrl(url);
            }
        }
        foreach (var child in item.Elements())
        {
            if (!string.Equals(child.Name.LocalName, "enclosure", StringComparison.OrdinalIgnoreCase)) continue;
            var url = child.Attribute("url")?.Value;
            var type = child.Attribute("type")?.Value;
            if (!string.IsNullOrWhiteSpace(url) && (type is null || type.StartsWith("image/", StringComparison.OrdinalIgnoreCase)))
                return AbsolutizeUrl(url);
        }
        if (!string.IsNullOrEmpty(description))
        {
            var m = Regex.Match(description, "<img[^>]+src=\"([^\"]+)\"", RegexOptions.IgnoreCase);
            if (!m.Success) m = Regex.Match(description, "<img[^>]+src='([^']+)'", RegexOptions.IgnoreCase);
            if (m.Success) return AbsolutizeUrl(m.Groups[1].Value);
        }
        return null;
    }

    private static string AbsolutizeUrl(string url)
    {
        var u = url.Trim();
        if (u.StartsWith("//", StringComparison.Ordinal)) return "https:" + u;
        return u;
    }

    internal static string StripHtml(string? html)
    {
        if (string.IsNullOrWhiteSpace(html)) return "";
        var text = Regex.Replace(html, @"(?is)<(script|style)\b.*?</\1>", " ");
        text = Regex.Replace(text, @"(?i)<br\s*/?>", " ");
        text = Regex.Replace(text, @"<[^>]+>", " ");
        text = WebUtility.HtmlDecode(text);
        text = Regex.Replace(text, @"\s+", " ").Trim();
        return text.Length > 400 ? text[..400].TrimEnd() + "…" : text;
    }

    private static List<NewsCategory> BuildCategories()
    {
        var categories = GlobalFeeds.Select(f => new NewsCategory { Name = f.Name, FeedUrl = f.FeedUrl, Icon = f.Icon }).ToList();
        string country;
        try { country = RegionInfo.CurrentRegion.TwoLetterISORegionName.ToUpperInvariant(); }
        catch { country = ""; }
        if (!string.IsNullOrEmpty(country) && LocalFeeds.TryGetValue(country, out var local))
        {
            foreach (var f in local)
            {
                if (!categories.Any(c => string.Equals(c.Name, f.Name, StringComparison.OrdinalIgnoreCase) &&
                                         string.Equals(c.FeedUrl, f.FeedUrl, StringComparison.OrdinalIgnoreCase)))
                    categories.Add(new NewsCategory { Name = f.Name, FeedUrl = f.FeedUrl, Icon = f.Icon });
            }
        }
        return categories;
    }

    private sealed record FeedDef(string Name, string FeedUrl, string Icon);

    private static readonly IReadOnlyList<FeedDef> GlobalFeeds =
    [
        new("Top Stories", "https://feeds.bbci.co.uk/news/rss.xml", "newspaper"),
        new("World", "https://rss.nytimes.com/services/xml/rss/nyt/World.xml", "language"),
        new("US News", "https://feeds.npr.org/1001/rss.xml", "newspaper"),
        new("Technology", "https://feeds.bbci.co.uk/news/technology/rss.xml", "desktop"),
        new("TechCrunch", "https://techcrunch.com/feed/", "code"),
        new("The Verge", "https://www.theverge.com/rss/index.xml", "code"),
        new("Wired", "https://www.wired.com/feed/rss", "code"),
        new("Ars Technica", "https://feeds.arstechnica.com/arstechnica/index", "code"),
        new("CNET", "https://www.cnet.com/rss/all/", "desktop"),
        new("Science", "https://feeds.bbci.co.uk/news/science_and_environment/rss.xml", "science"),
        new("Nature", "https://www.nature.com/nature.rss", "science"),
        new("New Scientist", "https://www.newscientist.com/feed/home", "science"),
        new("Business", "https://feeds.bbci.co.uk/news/business/rss.xml", "business"),
        new("Bloomberg", "https://www.bloomberg.com/feed/podcast/etf-report.xml", "business"),
        new("Forbes", "https://www.forbes.com/innovation/feed/", "business"),
        new("Sports", "https://feeds.bbci.co.uk/sport/rss.xml", "sports_soccer"),
        new("ESPN", "https://www.espn.com/espn/rss/news", "sports_soccer"),
        new("Sky Sports", "https://www.skysports.com/rss/12040", "sports_soccer"),
        new("Entertainment", "https://feeds.bbci.co.uk/news/entertainment_and_arts/rss.xml", "movie"),
        new("Variety", "https://variety.com/feed/", "movie"),
        new("Hollywood Reporter", "https://www.hollywoodreporter.com/feed/", "movie"),
        new("Gaming", "https://www.ign.com/rss/articles/feed", "sports_esports"),
        new("Polygon", "https://www.polygon.com/rss/index.xml", "sports_esports"),
        new("Health", "https://www.who.int/rss-feeds/news-english.xml", "local_hospital"),
        new("Politics", "https://www.politico.com/rss/politicopicks.xml", "account_balance"),
        new("AI & ML", "https://blog.google/technology/ai/rss", "smart_toy"),
        new("Security", "https://nakedsecurity.sophos.com/feed/", "security"),
        new("Space", "https://www.nasa.gov/rss/dyn/breaking_news.rss", "rocket_launch"),
        new("Environment", "https://www.theguardian.com/environment/rss", "eco"),
        new("Lifestyle", "https://www.apartmenttherapy.com/main.rss", "spa"),
        new("Photography", "https://www.dpreview.com/feeds/news", "camera_alt"),
        new("Startups", "https://www.inc.com/rss/startups.xml", "rocket"),
        new("Education", "https://www.edweek.org/feed/rss", "school"),
        new("Finance", "https://www.investopedia.com/feedbuilder/feed/getfeed?feedName=rss_headlines", "account_balance"),
        new("Travel", "https://www.lonelyplanet.com/news/feed/atom", "flight"),
        new("Food", "https://www.seriouseats.com/feed.xml", "restaurant"),
        new("Music", "https://www.billboard.com/feed/", "music_note"),
        new("Books", "https://www.goodreads.com/blog/feed", "menu_book"),
        new("Automotive", "https://www.motor1.com/rss/news/", "directions_car"),
    ];

    private static readonly IReadOnlyDictionary<string, IReadOnlyList<FeedDef>> LocalFeeds = new Dictionary<string, IReadOnlyList<FeedDef>>(StringComparer.OrdinalIgnoreCase)
    {
        ["US"] = [new("US News", "https://feeds.npr.org/1001/rss.xml", "newspaper"), new("Local US", "https://rss.nytimes.com/services/xml/rss/nyt/US.xml", "language")],
        ["GB"] = [new("UK News", "https://feeds.bbci.co.uk/news/uk/rss.xml", "newspaper"), new("Local UK", "https://www.theguardian.com/uk/rss", "language")],
        ["CA"] = [new("Canada News", "https://www.cbc.ca/cmlink/rss-canada", "newspaper"), new("Local Canada", "https://www.theglobeandmail.com/arc/outboundfeeds/rss/", "language")],
        ["AU"] = [new("Australia News", "https://www.abc.net.au/news/feed/51120/rss.xml", "newspaper"), new("Local AU", "https://www.smh.com.au/rss/feed.xml", "language")],
        ["IN"] = [new("India News", "https://timesofindia.indiatimes.com/rssfeeds/-2128936835.cms", "newspaper"), new("Local India", "https://www.thehindu.com/feeder/default.rss", "language")],
        ["NG"] = [new("Nigeria News", "https://punchng.com/feed/", "newspaper"), new("Local NG", "https://www.vanguardngr.com/feed/", "language")],
        ["ZA"] = [new("South Africa News", "https://www.news24.com/feeds/all-news.xml", "newspaper"), new("Local ZA", "https://www.timeslive.co.za/feed/", "language")],
        ["DE"] = [new("Germany News", "https://www.spiegel.de/schlagzeilen/tops/index.rss", "newspaper"), new("Local DE", "https://rss.dw.com/rdf/rss-en-all", "language")],
        ["FR"] = [new("France News", "https://www.lemonde.fr/rss/une.xml", "newspaper"), new("Local FR", "https://www.france24.com/en/rss", "language")],
        ["JP"] = [new("Japan News", "https://www3.nhk.or.jp/rss/news/cat0.xml", "newspaper"), new("Local JP", "https://feeds.japantimes.co.jp/en/news", "language")],
        ["BR"] = [new("Brazil News", "https://www.bbc.com/portuguese/topics/cdl8ykj8rally/index.xml", "newspaper"), new("Local BR", "https://www1.folha.uol.com.br/feed/rss.xml", "language")],
        ["KE"] = [new("Kenya News", "https://www.nation.co.ke/feed/", "newspaper"), new("Local KE", "https://www.standardmedia.co.ke/rss/", "language")],
    };

    public void Dispose()
    {
        if (_ownsHttp) _http.Dispose();
    }
}
