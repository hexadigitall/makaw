using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

internal sealed class NaturalSortComparer : IComparer<string>
{
    internal static readonly NaturalSortComparer Instance = new();

    public int Compare(string? x, string? y)
    {
        if (ReferenceEquals(x, y)) return 0;
        if (x is null) return -1;
        if (y is null) return 1;

        var ix = 0;
        var iy = 0;
        while (ix < x.Length && iy < y.Length)
        {
            var cx = x[ix];
            var cy = y[iy];
            if (char.IsDigit(cx) && char.IsDigit(cy))
            {
                var startX = ix;
                while (ix < x.Length && char.IsDigit(x[ix])) ix++;
                var startY = iy;
                while (iy < y.Length && char.IsDigit(y[iy])) iy++;

                var spanX = x.AsSpan(startX, ix - startX).TrimStart('0');
                var spanY = y.AsSpan(startY, iy - startY).TrimStart('0');
                if (spanX.Length != spanY.Length)
                    return spanX.Length.CompareTo(spanY.Length);
                var numCmp = spanX.CompareTo(spanY, StringComparison.Ordinal);
                if (numCmp != 0) return numCmp;
                var rawLenCmp = (ix - startX).CompareTo(iy - startY);
                if (rawLenCmp != 0) return rawLenCmp;
            }
            else
            {
                var ux = char.ToUpperInvariant(cx);
                var uy = char.ToUpperInvariant(cy);
                if (ux != uy) return ux.CompareTo(uy);
                ix++;
                iy++;
            }
        }
        return (x.Length - ix).CompareTo(y.Length - iy);
    }
}

internal sealed record SmartMixDefinition(string Key, string Label, IReadOnlyList<string> TrackPaths);

internal sealed record ParsedVideoMeta(string SeriesName, int? Season, int? Episode, string CleanTitle, bool IsSeries)
{
    internal string EpisodeCode => (Season, Episode) switch
    {
        ({ } s, { } e) => $"S{s:D2}E{e:D2}",
        (null, { } e) => $"E{e:D2}",
        _ => "",
    };

    internal string BadgeText => !IsSeries
        ? ""
        : string.IsNullOrEmpty(EpisodeCode)
            ? SeriesName
            : $"{EpisodeCode} · {SeriesName}";
}

internal sealed record VideoSeriesGroup(string Key, string Label, string SeriesName, IReadOnlyList<string> VideoPaths);

internal sealed record VideoWatchHistoryEntry(string Path, string Title, string WatchedUtc, double PositionSec, double DurationSec);

internal sealed class CinemaPlaybackSettings
{
    public double DefaultSpeed { get; set; } = 1.0;
    public bool AutoResume { get; set; } = true;
    public bool AutoNextEpisode { get; set; } = true;
    public bool AutoSubtitles { get; set; } = true;
}

internal static class VideoTitleParser
{
    private static readonly Regex SxxExx = new(@"(?i)(?:^|[\s._\-\[\(])S(?<s>\d{1,2})[\s._\-]*E(?<e>\d{1,3})(?:$|[\s._\-\]\)])", RegexOptions.Compiled);
    private static readonly Regex XNotation = new(@"(?i)(?:^|[\s._\-\[\(])(?<s>\d{1,2})x(?<e>\d{1,3})(?:$|[\s._\-\]\)])", RegexOptions.Compiled);
    private static readonly Regex SeasonEpisodeWords = new(@"(?i)(?:^|[\s._\-])Season[\s._\-]*(?<s>\d{1,2})[\s._\-]+(?:Episode|Ep)[\s._\-]*(?<e>\d{1,3})(?:$|[\s._\-])", RegexOptions.Compiled);
    private static readonly Regex EpisodeOnly = new(@"(?i)(?:^|[\s._\-\[\(])(?:Episode|Ep|E)[\s._\-]*(?<e>\d{1,3})(?:$|[\s._\-\]\)])", RegexOptions.Compiled);
    private static readonly Regex ReleaseNoise = new(@"(?i)\b(2160p|1080p|720p|480p|4k|uhd|hdr|x264|x265|h\.?264|h\.?265|hevc|av1|bluray|bdrip|web-dl|webdl|webrip|hdrip|dvdrip|aac|ac3|dts|10bit|repack|proper)\b", RegexOptions.Compiled);
    private static readonly Regex BracketTags = new(@"\[[^\]]*\]|\([^)]*\)", RegexOptions.Compiled);
    private static readonly Regex MultiSpaces = new(@"\s{2,}", RegexOptions.Compiled);

    internal static ParsedVideoMeta Parse(string fileName, string? manualSeriesOverride = null)
    {
        var stem = Path.GetFileNameWithoutExtension(fileName);
        if (string.IsNullOrWhiteSpace(stem)) stem = fileName;

        int? season = null;
        int? episode = null;
        var prefixEnd = -1;

        var m = SxxExx.Match(stem);
        if (m.Success)
        {
            season = int.Parse(m.Groups["s"].Value, CultureInfo.InvariantCulture);
            episode = int.Parse(m.Groups["e"].Value, CultureInfo.InvariantCulture);
            prefixEnd = m.Index;
        }
        else if ((m = XNotation.Match(stem)).Success)
        {
            season = int.Parse(m.Groups["s"].Value, CultureInfo.InvariantCulture);
            episode = int.Parse(m.Groups["e"].Value, CultureInfo.InvariantCulture);
            prefixEnd = m.Index;
        }
        else if ((m = SeasonEpisodeWords.Match(stem)).Success)
        {
            season = int.Parse(m.Groups["s"].Value, CultureInfo.InvariantCulture);
            episode = int.Parse(m.Groups["e"].Value, CultureInfo.InvariantCulture);
            prefixEnd = m.Index;
        }
        else if ((m = EpisodeOnly.Match(stem)).Success)
        {
            episode = int.Parse(m.Groups["e"].Value, CultureInfo.InvariantCulture);
            prefixEnd = m.Index;
        }

        var cleanTitle = CleanTokens(stem);
        var detectedSeries = prefixEnd > 0 ? CleanTokens(stem[..prefixEnd]) : "";
        if (!string.IsNullOrWhiteSpace(manualSeriesOverride))
        {
            var manual = manualSeriesOverride.Trim();
            return new ParsedVideoMeta(manual, season, episode, cleanTitle, IsSeries: true);
        }

        if ((season is not null || episode is not null) && !string.IsNullOrWhiteSpace(detectedSeries))
        {
            return new ParsedVideoMeta(detectedSeries, season, episode, cleanTitle, IsSeries: true);
        }

        return new ParsedVideoMeta("", season, episode, cleanTitle, IsSeries: false);
    }

    private static string CleanTokens(string raw)
    {
        var s = BracketTags.Replace(raw, " ");
        s = s.Replace('.', ' ').Replace('_', ' ');
        s = ReleaseNoise.Replace(s, " ");
        s = MultiSpaces.Replace(s, " ").Trim(' ', '-', '·');
        return s.Length > 0 ? s : raw.Trim();
    }
}

internal static class VideoSeriesContinuity
{
    internal static IReadOnlyList<VideoSeriesGroup> BuildSeriesGroups(
        IReadOnlyList<(string Path, string FileName)> videos,
        IReadOnlyDictionary<string, string>? overrides = null)
    {
        var grouped = new Dictionary<string, (string DisplayName, List<(string Path, string FileName, ParsedVideoMeta Meta)> Items)>(StringComparer.OrdinalIgnoreCase);
        foreach (var (path, fileName) in videos)
        {
            string? ov = null;
            overrides?.TryGetValue(path, out ov);
            var meta = VideoTitleParser.Parse(fileName, ov);
            if (!meta.IsSeries || string.IsNullOrWhiteSpace(meta.SeriesName)) continue;

            if (!grouped.TryGetValue(meta.SeriesName, out var bucket))
            {
                bucket = (meta.SeriesName, []);
                grouped[meta.SeriesName] = bucket;
            }
            bucket.Items.Add((path, fileName, meta));
        }

        var results = new List<VideoSeriesGroup>();
        foreach (var pair in grouped.OrderBy(p => p.Value.DisplayName, NaturalSortComparer.Instance))
        {
            var sortedPaths = SortSeriesItems(pair.Value.Items).Select(i => i.Path).ToArray();
            var label = $"Series: {pair.Value.DisplayName} ({sortedPaths.Length})";
            results.Add(new VideoSeriesGroup($"series:{pair.Value.DisplayName.ToLowerInvariant()}", label, pair.Value.DisplayName, sortedPaths));
        }
        return results;
    }

    internal static string? FindNextEpisodePath(
        string currentPath,
        IReadOnlyList<(string Path, string FileName)> videos,
        IReadOnlyDictionary<string, string>? overrides = null)
    {
        var currentItem = videos.FirstOrDefault(v => string.Equals(v.Path, currentPath, StringComparison.OrdinalIgnoreCase));
        if (string.IsNullOrEmpty(currentItem.Path)) return null;

        string? curOverride = null;
        overrides?.TryGetValue(currentItem.Path, out curOverride);
        var curMeta = VideoTitleParser.Parse(currentItem.FileName, curOverride);
        if (!curMeta.IsSeries || string.IsNullOrWhiteSpace(curMeta.SeriesName)) return null;

        var siblings = new List<(string Path, string FileName, ParsedVideoMeta Meta)>();
        foreach (var (path, fileName) in videos)
        {
            string? ov = null;
            overrides?.TryGetValue(path, out ov);
            var meta = VideoTitleParser.Parse(fileName, ov);
            if (meta.IsSeries && string.Equals(meta.SeriesName, curMeta.SeriesName, StringComparison.OrdinalIgnoreCase))
            {
                siblings.Add((path, fileName, meta));
            }
        }

        var ordered = SortSeriesItems(siblings);
        for (var i = 0; i < ordered.Count; i++)
        {
            if (string.Equals(ordered[i].Path, currentPath, StringComparison.OrdinalIgnoreCase))
            {
                return i + 1 < ordered.Count ? ordered[i + 1].Path : null;
            }
        }
        return null;
    }

    private static List<(string Path, string FileName, ParsedVideoMeta Meta)> SortSeriesItems(
        List<(string Path, string FileName, ParsedVideoMeta Meta)> items)
    {
        items.Sort((a, b) =>
        {
            var sa = a.Meta.Season ?? (a.Meta.Episode.HasValue ? 1 : int.MaxValue);
            var sb = b.Meta.Season ?? (b.Meta.Episode.HasValue ? 1 : int.MaxValue);
            if (sa != sb) return sa.CompareTo(sb);
            var ea = a.Meta.Episode ?? int.MaxValue;
            var eb = b.Meta.Episode ?? int.MaxValue;
            if (ea != eb) return ea.CompareTo(eb);
            return NaturalSortComparer.Instance.Compare(a.FileName, b.FileName);
        });
        return items;
    }
}

internal static class MediaColorSampler
{
    internal static (byte R, byte G, byte B) ExtractAccentRgb(ReadOnlySpan<byte> bgraPixels, int width, int height)
    {
        const byte defaultR = 88, defaultG = 166, defaultB = 255;
        if (width <= 0 || height <= 0 || bgraPixels.Length < width * height * 4)
            return (defaultR, defaultG, defaultB);

        var totalPixels = width * height;
        var step = Math.Max(1, totalPixels / 400);
        // 12 hue buckets (30 deg each) storing accumulated weighted R, G, B, score
        var bucketScore = new double[12];
        var bucketR = new double[12];
        var bucketG = new double[12];
        var bucketB = new double[12];

        for (var p = 0; p < totalPixels; p += step)
        {
            var idx = p * 4;
            var b = bgraPixels[idx];
            var g = bgraPixels[idx + 1];
            var r = bgraPixels[idx + 2];
            var a = bgraPixels[idx + 3];
            if (a < 128) continue;

            var max = Math.Max(r, Math.Max(g, b));
            var min = Math.Min(r, Math.Min(g, b));
            var delta = max - min;
            if (max < 28 || min > 235 || delta < 22) continue;

            var sat = delta / (double)max;
            var hue = 0.0;
            if (delta > 0)
            {
                if (max == r) hue = ((g - b) / (double)delta) % 6.0;
                else if (max == g) hue = ((b - r) / (double)delta) + 2.0;
                else hue = ((r - g) / (double)delta) + 4.0;
                hue *= 60.0;
                if (hue < 0) hue += 360.0;
            }
            var bucket = Math.Clamp((int)(hue / 30.0), 0, 11);
            var weight = sat * (0.5 + 0.5 * (max / 255.0));
            bucketScore[bucket] += weight;
            bucketR[bucket] += r * weight;
            bucketG[bucket] += g * weight;
            bucketB[bucket] += b * weight;
        }

        var best = -1;
        var bestScore = 0.0;
        for (var i = 0; i < 12; i++)
        {
            if (bucketScore[i] > bestScore)
            {
                bestScore = bucketScore[i];
                best = i;
            }
        }

        if (best < 0 || bestScore <= 0.01) return (defaultR, defaultG, defaultB);

        var avgR = Math.Clamp((int)Math.Round(bucketR[best] / bestScore), 48, 235);
        var avgG = Math.Clamp((int)Math.Round(bucketG[best] / bestScore), 48, 235);
        var avgB = Math.Clamp((int)Math.Round(bucketB[best] / bestScore), 48, 235);
        return ((byte)avgR, (byte)avgG, (byte)avgB);
    }
}

internal static class MediaIntelligence
{
    private static readonly UTF8Encoding Utf8NoBom = new(encoderShouldEmitUTF8Identifier: false);
    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        WriteIndented = true,
        PropertyNameCaseInsensitive = true,
    };

    internal static IReadOnlyList<SmartMixDefinition> BuildSmartMixes(IReadOnlyList<MusicTrack> tracks)
    {
        if (tracks.Count == 0) return [];
        var mixes = new List<SmartMixDefinition>();

        var needsAttention = tracks.Where(t => t.NeedsAttention).Select(t => t.Path).ToArray();
        if (needsAttention.Length > 0)
        {
            mixes.Add(new SmartMixDefinition("smart:needs-attention", $"Smart: Needs Attention ({needsAttention.Length})", needsAttention));
        }

        var lossless = tracks.Where(t => t.IsLossless).Select(t => t.Path).ToArray();
        if (lossless.Length > 0)
        {
            mixes.Add(new SmartMixDefinition("smart:lossless", $"Smart: Lossless / High-Res ({lossless.Length})", lossless));
        }

        var byArtist = tracks
            .Where(t => !string.IsNullOrWhiteSpace(t.Artist))
            .GroupBy(t => t.Artist.Trim(), StringComparer.OrdinalIgnoreCase)
            .Where(g => g.Count() >= 2)
            .OrderByDescending(g => g.Count())
            .ThenBy(g => g.Key, NaturalSortComparer.Instance)
            .Take(6);
        foreach (var group in byArtist)
        {
            var paths = group.Select(t => t.Path).ToArray();
            mixes.Add(new SmartMixDefinition($"smart:artist:{group.Key.ToLowerInvariant()}", $"Smart: Artist — {group.Key} ({paths.Length})", paths));
        }

        var byGenre = tracks
            .Where(t => !string.IsNullOrWhiteSpace(t.Genre))
            .GroupBy(t => t.Genre.Trim(), StringComparer.OrdinalIgnoreCase)
            .Where(g => g.Count() >= 2)
            .OrderByDescending(g => g.Count())
            .ThenBy(g => g.Key, NaturalSortComparer.Instance)
            .Take(4);
        foreach (var group in byGenre)
        {
            var paths = group.Select(t => t.Path).ToArray();
            mixes.Add(new SmartMixDefinition($"smart:genre:{group.Key.ToLowerInvariant()}", $"Smart: Genre — {group.Key} ({paths.Length})", paths));
        }

        return mixes;
    }

    internal static List<VideoWatchHistoryEntry> LoadWatchHistory(string profilePath)
    {
        if (string.IsNullOrWhiteSpace(profilePath)) return [];
        return ReadJson<List<VideoWatchHistoryEntry>>(Path.Combine(profilePath, "video-watch-history.json"));
    }

    internal static List<VideoWatchHistoryEntry> RecordWatchHistory(
        string profilePath,
        string videoPath,
        string title,
        double positionSec,
        double durationSec)
    {
        var list = LoadWatchHistory(profilePath);
        list.RemoveAll(e => string.Equals(e.Path, videoPath, StringComparison.OrdinalIgnoreCase));
        list.Insert(0, new VideoWatchHistoryEntry(
            videoPath,
            title,
            DateTime.UtcNow.ToString("o", CultureInfo.InvariantCulture),
            Math.Max(0, Math.Round(positionSec, 1)),
            Math.Max(0, Math.Round(durationSec, 1))));
        if (list.Count > 100) list.RemoveRange(100, list.Count - 100);
        if (!string.IsNullOrWhiteSpace(profilePath))
        {
            WriteJson(Path.Combine(profilePath, "video-watch-history.json"), list);
        }
        return list;
    }

    internal static void ClearWatchHistory(string profilePath)
    {
        if (string.IsNullOrWhiteSpace(profilePath)) return;
        WriteJson(Path.Combine(profilePath, "video-watch-history.json"), Array.Empty<VideoWatchHistoryEntry>());
    }

    internal static Dictionary<string, string> LoadSeriesOverrides(string profilePath)
    {
        if (string.IsNullOrWhiteSpace(profilePath)) return new(StringComparer.OrdinalIgnoreCase);
        var loaded = ReadJson<Dictionary<string, string>>(Path.Combine(profilePath, "video-series-overrides.json"));
        return new Dictionary<string, string>(loaded, StringComparer.OrdinalIgnoreCase);
    }

    internal static void SetSeriesOverride(string profilePath, Dictionary<string, string> overrides, string videoPath, string seriesName)
    {
        var trimmed = seriesName.Trim();
        if (trimmed.Length == 0) overrides.Remove(videoPath);
        else overrides[videoPath] = trimmed;
        if (!string.IsNullOrWhiteSpace(profilePath))
        {
            WriteJson(Path.Combine(profilePath, "video-series-overrides.json"), overrides);
        }
    }

    internal static CinemaPlaybackSettings LoadCinemaSettings(string profilePath)
    {
        if (string.IsNullOrWhiteSpace(profilePath)) return new CinemaPlaybackSettings();
        return ReadJson<CinemaPlaybackSettings>(Path.Combine(profilePath, "video-settings.json"));
    }

    internal static void SaveCinemaSettings(string profilePath, CinemaPlaybackSettings settings)
    {
        if (string.IsNullOrWhiteSpace(profilePath)) return;
        WriteJson(Path.Combine(profilePath, "video-settings.json"), settings);
    }

    private static T ReadJson<T>(string path) where T : new()
    {
        try
        {
            if (!File.Exists(path)) return new T();
            return JsonSerializer.Deserialize<T>(File.ReadAllText(path, Encoding.UTF8), JsonOptions) ?? new T();
        }
        catch
        {
            return new T();
        }
    }

    private static void WriteJson<T>(string path, T value)
    {
        var dir = Path.GetDirectoryName(path);
        if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
        var tmp = path + ".tmp";
        File.WriteAllText(tmp, JsonSerializer.Serialize(value, JsonOptions), Utf8NoBom);
        File.Move(tmp, path, overwrite: true);
    }
}
