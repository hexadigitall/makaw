using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

internal sealed record LyricLine(TimeSpan? Timestamp, string Text)
{
    public string TimeLabel => Timestamp is { } t ? $"{(int)t.TotalMinutes:00}:{t.Seconds:00}" : "";
}

internal sealed record ParsedLyrics(IReadOnlyList<LyricLine> Lines, bool IsTimed, TimeSpan EmbeddedOffset);

internal sealed record SubtitleCue(TimeSpan Start, TimeSpan End, string Text);

/// <summary>
/// Read-only sidecar parsers for timed .lrc lyrics and .srt/.vtt video subtitles.
/// Respects FileExclusionFilter and bounded file sizes without altering source files.
/// </summary>
internal static partial class MediaSidecarParser
{
    private const int MaxLyricsBytes = 512 * 1024;
    private const int MaxSubtitleBytes = 2 * 1024 * 1024;

    [GeneratedRegex(@"\[(\d{1,3}):(\d{2})(?:[\.:](\d{1,3}))?\]")]
    private static partial Regex LrcTagRegex();

    [GeneratedRegex(@"\[offset:\s*([+-]?\d+)\s*\]", RegexOptions.IgnoreCase)]
    private static partial Regex LrcOffsetRegex();

    [GeneratedRegex(@"<[^>]+>")]
    private static partial Regex HtmlTagRegex();

    internal static string? TryFindSiblingLyrics(string audioPath)
    {
        var dir = Path.GetDirectoryName(audioPath);
        var stem = Path.GetFileNameWithoutExtension(audioPath);
        if (string.IsNullOrEmpty(dir) || string.IsNullOrEmpty(stem)) return null;

        foreach (var ext in new[] { ".lrc", ".txt" })
        {
            var candidate = Path.Combine(dir, stem + ext);
            if (!FileExclusionFilter.ShouldExclude(candidate) && File.Exists(candidate))
            {
                return candidate;
            }
        }
        return null;
    }

    internal static ParsedLyrics ParseLrc(string filePath)
    {
        if (FileExclusionFilter.ShouldExclude(filePath))
            throw new IOException("Lyrics file is excluded by Makaw privacy policy.");

        var info = new FileInfo(filePath);
        if (!info.Exists || info.Length == 0 || info.Length > MaxLyricsBytes)
            return new ParsedLyrics([], false, TimeSpan.Zero);

        var text = File.ReadAllText(filePath, Encoding.UTF8);
        var embeddedOffset = TimeSpan.Zero;
        var timed = new List<LyricLine>();
        var plain = new List<LyricLine>();

        foreach (var raw in text.Replace("\r\n", "\n").Split('\n'))
        {
            var line = raw.Trim();
            if (line.Length == 0) continue;

            var offMatch = LrcOffsetRegex().Match(line);
            if (offMatch.Success && int.TryParse(offMatch.Groups[1].Value, NumberStyles.Integer, CultureInfo.InvariantCulture, out var ms))
            {
                embeddedOffset = TimeSpan.FromMilliseconds(ms);
                continue;
            }

            var tags = LrcTagRegex().Matches(line);
            if (tags.Count > 0)
            {
                var lyricText = LrcTagRegex().Replace(line, "").Trim();
                if (lyricText.Length == 0) continue;
                foreach (Match m in tags)
                {
                    var min = int.Parse(m.Groups[1].Value, CultureInfo.InvariantCulture);
                    var sec = int.Parse(m.Groups[2].Value, CultureInfo.InvariantCulture);
                    var fracStr = m.Groups[3].Value;
                    var millis = fracStr.Length switch
                    {
                        1 => int.Parse(fracStr, CultureInfo.InvariantCulture) * 100,
                        2 => int.Parse(fracStr, CultureInfo.InvariantCulture) * 10,
                        3 => int.Parse(fracStr, CultureInfo.InvariantCulture),
                        _ => 0,
                    };
                    var ts = new TimeSpan(0, 0, min, sec, millis);
                    timed.Add(new LyricLine(ts, lyricText));
                }
            }
            else if (!(line.StartsWith('[') && line.EndsWith(']') && line.Contains(':')))
            {
                plain.Add(new LyricLine(null, line));
            }
        }

        if (timed.Count > 0)
        {
            timed.Sort((a, b) => Nullable.Compare(a.Timestamp, b.Timestamp));
            return new ParsedLyrics(timed, true, embeddedOffset);
        }

        return new ParsedLyrics(plain, false, TimeSpan.Zero);
    }

    internal static int ActiveLyricIndex(ParsedLyrics lyrics, TimeSpan position, TimeSpan userOffset)
    {
        if (!lyrics.IsTimed || lyrics.Lines.Count == 0) return -1;
        var effective = position + lyrics.EmbeddedOffset + userOffset;
        var lo = 0;
        var hi = lyrics.Lines.Count - 1;
        var best = -1;
        while (lo <= hi)
        {
            var mid = lo + (hi - lo) / 2;
            if (lyrics.Lines[mid].Timestamp is { } ts && ts <= effective)
            {
                best = mid;
                lo = mid + 1;
            }
            else
            {
                hi = mid - 1;
            }
        }
        return best;
    }

    internal static string? TryFindSiblingSubtitle(string videoPath)
    {
        var dir = Path.GetDirectoryName(videoPath);
        var stem = Path.GetFileNameWithoutExtension(videoPath);
        if (string.IsNullOrEmpty(dir) || string.IsNullOrEmpty(stem)) return null;

        foreach (var ext in new[] { ".srt", ".vtt" })
        {
            var candidate = Path.Combine(dir, stem + ext);
            if (!FileExclusionFilter.ShouldExclude(candidate) && File.Exists(candidate))
            {
                return candidate;
            }
        }
        return null;
    }

    internal static IReadOnlyList<SubtitleCue> ParseSubtitles(string filePath)
    {
        if (FileExclusionFilter.ShouldExclude(filePath))
            throw new IOException("Subtitle file is excluded by Makaw privacy policy.");

        var info = new FileInfo(filePath);
        if (!info.Exists || info.Length == 0 || info.Length > MaxSubtitleBytes)
            return [];

        var raw = File.ReadAllText(filePath, Encoding.UTF8).TrimStart('\uFEFF');
        var blocks = raw.Replace("\r\n", "\n").Split("\n\n", StringSplitOptions.RemoveEmptyEntries);
        var cues = new List<SubtitleCue>();

        foreach (var block in blocks)
        {
            var lines = block.Split('\n', StringSplitOptions.RemoveEmptyEntries);
            if (lines.Length == 0) continue;
            if (lines[0].StartsWith("WEBVTT", StringComparison.OrdinalIgnoreCase) ||
                lines[0].StartsWith("NOTE", StringComparison.OrdinalIgnoreCase))
            {
                continue;
            }

            var timeIdx = Array.FindIndex(lines, l => l.Contains("-->", StringComparison.Ordinal));
            if (timeIdx < 0 || timeIdx + 1 >= lines.Length) continue;

            if (!TryParseCueRange(lines[timeIdx], out var start, out var end)) continue;
            var body = string.Join("\n", lines.Skip(timeIdx + 1)).Trim();
            body = HtmlTagRegex().Replace(body, "").Trim();
            if (body.Length > 0)
            {
                cues.Add(new SubtitleCue(start, end, body));
            }
        }

        cues.Sort((a, b) => a.Start.CompareTo(b.Start));
        return cues;
    }

    internal static string ActiveSubtitleText(IReadOnlyList<SubtitleCue> cues, TimeSpan position, TimeSpan offset)
    {
        if (cues.Count == 0) return "";
        var effective = position + offset;
        var active = new List<string>(2);
        foreach (var cue in cues)
        {
            if (effective >= cue.Start && effective <= cue.End)
            {
                active.Add(cue.Text);
            }
            else if (cue.Start > effective)
            {
                break;
            }
        }
        return active.Count == 0 ? "" : string.Join("\n", active);
    }

    private static bool TryParseCueRange(string line, out TimeSpan start, out TimeSpan end)
    {
        start = end = TimeSpan.Zero;
        var arrow = line.IndexOf("-->", StringComparison.Ordinal);
        if (arrow < 0) return false;
        var left = line[..arrow].Trim();
        var rightPart = line[(arrow + 3)..].Trim();
        var space = rightPart.IndexOf(' ');
        var right = space > 0 ? rightPart[..space] : rightPart;
        return TryParseTimestamp(left, out start) && TryParseTimestamp(right, out end) && end >= start;
    }

    private static bool TryParseTimestamp(string raw, out TimeSpan result)
    {
        result = TimeSpan.Zero;
        var normalized = raw.Replace(',', '.').Trim();
        var parts = normalized.Split(':');
        if (parts.Length == 2)
        {
            normalized = "00:" + normalized;
        }
        else if (parts.Length != 3)
        {
            return false;
        }
        return TimeSpan.TryParseExact(normalized, [@"hh\:mm\:ss\.fff", @"h\:mm\:ss\.fff", @"hh\:mm\:ss\.ff", @"hh\:mm\:ss"],
            CultureInfo.InvariantCulture, out result);
    }
}
