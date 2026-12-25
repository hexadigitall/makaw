using System.Text.RegularExpressions;

namespace Makaw.Desktop.Platform;

/// <summary>
/// Normalizes song titles/artists coming from streaming catalogs (YouTube
/// video titles, channel names) so they display cleanly and can be matched
/// by the lyrics lookup and download de-duplication.
/// Port of Android `song_title_cleaner.dart` (AN-PARITY-ECHODISCOVER mirror).
/// </summary>
internal static partial class SongTitleCleaner
{
    private const string NoiseKeywords =
        @"(official\s+(?:music\s+)?video|official\s+audio|official|music\s+video|lyric\s+video|lyrics?|visualizer|audio|video|hd|hq|4k|8k|1080p|720p|mv|m/v|full\s+video|explicit|clean\s+version|color\s+coded|closed\s+captions?|with\s+lyrics)";

    [GeneratedRegex(@"[\(\[\{][^\)\]\}]*\b" + NoiseKeywords + @"\b[^\)\]\}]*[\)\]\}]", RegexOptions.IgnoreCase)]
    private static partial Regex BracketNoiseRegex();

    [GeneratedRegex(@"\s*[-–—|]\s*[^-–—|]*\b" + NoiseKeywords + @"\b.*$", RegexOptions.IgnoreCase)]
    private static partial Regex DashNoiseRegex();

    [GeneratedRegex(@"\s*\b" + NoiseKeywords + @"\b\s*$", RegexOptions.IgnoreCase)]
    private static partial Regex TrailingNoiseRegex();

    [GeneratedRegex(@"[\(\[]\s*(feat\.?|ft\.?|featuring)\b[^\)\]]*[\)\]]", RegexOptions.IgnoreCase)]
    private static partial Regex FeatBracketRegex();

    [GeneratedRegex(@"\s+\b(feat\.?|ft\.?|featuring)\b.*$", RegexOptions.IgnoreCase)]
    private static partial Regex FeatTailRegex();

    [GeneratedRegex(@"[\(\[\{][^\)\]\}]*[\)\]\}]")]
    private static partial Regex AllBracketsRegex();

    [GeneratedRegex(@"\s+")]
    private static partial Regex WhitespaceRegex();

    [GeneratedRegex(@"^[\s\-–—|:•·]+")]
    private static partial Regex LeadingSeparatorRegex();

    [GeneratedRegex(@"[\s\-–—|:•·]+$")]
    private static partial Regex TrailingSeparatorRegex();

    [GeneratedRegex("""^["“”'‘’]+|["“”'‘’]+$""")]
    private static partial Regex SurroundingQuotesRegex();

    [GeneratedRegex(@"\s*-\s*topic\s*$", RegexOptions.IgnoreCase)]
    private static partial Regex TopicSuffixRegex();

    [GeneratedRegex(@"\s*official\s*$", RegexOptions.IgnoreCase)]
    private static partial Regex OfficialSuffixRegex();

    [GeneratedRegex(@"^(.*?)\s*vevo$", RegexOptions.IgnoreCase)]
    private static partial Regex VevoSuffixRegex();

    [GeneratedRegex(@"\s+[-\u2013\u2014]\s+")]
    private static partial Regex ArtistTitleSeparatorRegex();

    [GeneratedRegex(@"[^a-z0-9]+")]
    private static partial Regex NonAlnumRegex();

    private static string Collapse(string value) => WhitespaceRegex().Replace(value, " ").Trim();

    private static string StripNoise(string raw)
    {
        var t = raw.Trim();
        if (t.Length == 0) return t;
        var previous = "";
        var guard = 0;
        while (t != previous && guard++ < 4)
        {
            previous = t;
            t = BracketNoiseRegex().Replace(t, " ");
            t = DashNoiseRegex().Replace(t, " ");
            t = TrailingNoiseRegex().Replace(t, " ");
        }
        t = LeadingSeparatorRegex().Replace(t, "");
        t = TrailingSeparatorRegex().Replace(t, "");
        t = SurroundingQuotesRegex().Replace(t, "");
        return Collapse(t);
    }

    internal static string CleanTitle(string raw)
    {
        var cleaned = StripNoise(raw);
        return cleaned.Length == 0 ? raw.Trim() : cleaned;
    }

    internal static string CleanArtist(string raw)
    {
        var t = raw.Trim();
        if (t.Length == 0) return t;
        t = TopicSuffixRegex().Replace(t, "");
        t = OfficialSuffixRegex().Replace(t, "");
        // "DrakeVEVO" -> "Drake" (keep short names that merely end in vevo).
        var vevo = VevoSuffixRegex().Match(t);
        if (vevo.Success && vevo.Groups[1].Value.Trim().Length >= 3)
            t = vevo.Groups[1].Value;
        t = StripNoise(t);
        return t.Length == 0 ? raw.Trim() : t;
    }

    private static bool LooksUnknown(string artist)
    {
        var a = artist.Trim().ToLowerInvariant();
        return a.Length == 0 ||
            a == "unknown" ||
            a == "unknown artist" ||
            a == "various artists" ||
            a == "topic";
    }

    private static string Norm(string s) => NonAlnumRegex().Replace(s.ToLowerInvariant(), "");

    /// <summary>
    /// Returns cleaned display title/artist. Splits "Artist - Song" YouTube
    /// titles when the channel name matches (or is missing), and strips
    /// "(Official Video)" / "[Lyrics]" / "- Topic" noise.
    /// </summary>
    internal static (string Title, string Artist) Clean(string rawTitle, string rawArtist)
    {
        var title = CleanTitle(rawTitle);
        var artist = CleanArtist(rawArtist);
        var sep = ArtistTitleSeparatorRegex().Match(title);
        if (sep.Success)
        {
            var left = title[..sep.Index].Trim();
            var right = title[(sep.Index + sep.Length)..].Trim();
            if (left.Length > 0 && right.Length > 0)
            {
                var leftNorm = Norm(left);
                var artistNorm = Norm(artist);
                var split =
                    LooksUnknown(artist) ||
                    leftNorm == artistNorm ||
                    (artistNorm.Length > 0 &&
                     (leftNorm.Contains(artistNorm, StringComparison.Ordinal) ||
                      artistNorm.Contains(leftNorm, StringComparison.Ordinal)));
                if (split)
                {
                    artist = CleanArtist(left);
                    title = CleanTitle(right);
                }
            }
        }
        if (LooksUnknown(artist) && !LooksUnknown(rawArtist))
            artist = CleanArtist(rawArtist);
        return (
            title.Length == 0 ? rawTitle.Trim() : title,
            artist.Length == 0 ? rawArtist.Trim() : artist);
    }

    /// <summary>
    /// Ordered lyric-search candidates, cleanest first. Handles
    /// "Artist - Song (Official Video) [feat. X]", channel-suffixed artists,
    /// and bracketed version tags.
    /// </summary>
    internal static IReadOnlyList<(string Title, string Artist)> LyricsCandidates(string rawTitle, string rawArtist)
    {
        var cleaned = Clean(rawTitle, rawArtist);
        var outList = new List<(string Title, string Artist)>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        void Add(string title, string artist)
        {
            var t = Collapse(title);
            var a = Collapse(artist);
            if (t.Length == 0) return;
            if (seen.Add($"{t.ToLowerInvariant()}|{a.ToLowerInvariant()}"))
                outList.Add((t, a));
        }

        Add(cleaned.Title, cleaned.Artist);
        // Drop feat clauses for a broader lyric match.
        var noFeat = Collapse(FeatTailRegex().Replace(FeatBracketRegex().Replace(cleaned.Title, " "), " "));
        Add(noFeat, cleaned.Artist);
        // Drop remaining bracketed version tags, e.g. "(Remix)" / "(Live)".
        var bare = Collapse(AllBracketsRegex().Replace(noFeat, " "));
        Add(bare, cleaned.Artist);
        // If the title still starts with "Artist - Song", try splitting it.
        var sep = ArtistTitleSeparatorRegex().Match(bare);
        if (sep.Success)
        {
            var left = bare[..sep.Index].Trim();
            var right = bare[(sep.Index + sep.Length)..].Trim();
            if (left.Length > 0 && right.Length > 0)
            {
                Add(right, LooksUnknown(cleaned.Artist) ? left : cleaned.Artist);
                Add(right, left);
            }
        }
        return outList;
    }
}
