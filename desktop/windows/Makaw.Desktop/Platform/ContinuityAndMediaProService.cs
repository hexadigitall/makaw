using System.Diagnostics;
using System.Globalization;
using System.Net;
using System.Net.Http.Headers;
using System.Net.Sockets;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

// ---------- 1. Echo Lyrics .lrc Creator & Sanitizer (WD-PARITY-AILYR) ----------

internal static partial class LyricsCreatorService
{
    private static readonly string[] PromoMarkers =
    [
        "www.",
        "http://",
        "https://",
        "lyrics provided by",
        "provided by ",
        "embed",
        "[ad]",
        "musixmatch",
        "azlyrics",
        "genius.com",
        "lyricsondemand",
        "powered by",
    ];

    /// <summary>Strips HTML tags, promo/ad lines, and redundant blank lines from raw lyric text.</summary>
    internal static string SanitizeLyrics(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw)) return string.Empty;

        var normalized = raw.Replace("\r\n", "\n").Replace('\r', '\n');
        var result = new List<string>();
        var prevBlank = false;

        foreach (var rawLine in normalized.Split('\n'))
        {
            var cleaned = HtmlTagRegex().Replace(rawLine, string.Empty).Trim();
            if (cleaned.Length == 0)
            {
                if (!prevBlank && result.Count > 0)
                {
                    result.Add(string.Empty);
                    prevBlank = true;
                }
                continue;
            }

            if (PromoMarkers.Any(m => cleaned.Contains(m, StringComparison.OrdinalIgnoreCase)))
            {
                continue;
            }

            result.Add(cleaned);
            prevBlank = false;
        }

        while (result.Count > 0 && result[^1].Length == 0)
        {
            result.RemoveAt(result.Count - 1);
        }
        return string.Join("\n", result);
    }

    /// <summary>Formats a playback position as a standard LRC timestamp [mm:ss.ff].</summary>
    internal static string FormatLrcTimestamp(TimeSpan position)
    {
        if (position < TimeSpan.Zero) position = TimeSpan.Zero;
        var totalMinutes = (int)position.TotalMinutes;
        var seconds = position.Seconds;
        var centiseconds = position.Milliseconds / 10;
        return $"[{totalMinutes:D2}:{seconds:D2}.{centiseconds:D2}]";
    }

    /// <summary>Prepends or replaces an LRC timestamp on the specified 0-based line index.</summary>
    internal static string StampLineAtIndex(string? text, int lineIndex, TimeSpan position)
    {
        var lines = (text ?? string.Empty).Replace("\r\n", "\n").Replace('\r', '\n').Split('\n');
        if (lines.Length == 0) return FormatLrcTimestamp(position) + " ";

        var clamped = Math.Clamp(lineIndex, 0, lines.Length - 1);
        var existing = LeadingLrcTimestampRegex().Replace(lines[clamped], string.Empty).TrimStart();
        lines[clamped] = $"{FormatLrcTimestamp(position)} {existing}".TrimEnd();
        return string.Join("\n", lines);
    }

    /// <summary>Builds a normalized .lrc document with metadata tags and sanitized body lines.</summary>
    internal static string BuildLrcDocument(string? title, string? artist, string? body)
    {
        var sb = new StringBuilder();
        var cleanBody = SanitizeLyrics(body);

        var hasTi = MetadataTagRegex().IsMatch(cleanBody);
        if (!hasTi)
        {
            if (!string.IsNullOrWhiteSpace(title))
                sb.Append("[ti:").Append(title.Trim()).AppendLine("]");
            if (!string.IsNullOrWhiteSpace(artist))
                sb.Append("[ar:").Append(artist.Trim()).AppendLine("]");
            sb.AppendLine("[by:Makaw Echo]");
        }

        if (cleanBody.Length > 0)
        {
            sb.Append(cleanBody.Replace("\n", Environment.NewLine));
            sb.AppendLine();
        }
        return sb.ToString();
    }

    internal static string GetSiblingLrcPath(string audioPath)
    {
        if (string.IsNullOrWhiteSpace(audioPath))
            throw new ReaderException("Choose an audio track before saving a sibling .lrc file.");
        return Path.ChangeExtension(Path.GetFullPath(audioPath), ".lrc");
    }

    /// <summary>Atomically writes a sibling .lrc file beside the audio track, enforcing FileExclusionFilter.</summary>
    internal static string SaveSiblingLrc(string audioPath, string lrcContent)
    {
        var targetPath = GetSiblingLrcPath(audioPath);
        if (FileExclusionFilter.ShouldExclude(targetPath))
            throw new ReaderException("Target lyrics path is excluded by Makaw privacy rules.");

        AtomicWriteText(targetPath, lrcContent ?? string.Empty);
        return targetPath;
    }

    internal static void AtomicWriteText(string targetPath, string content)
    {
        var full = Path.GetFullPath(targetPath);
        var dir = Path.GetDirectoryName(full) ?? throw new ReaderException("Invalid output folder.");
        Directory.CreateDirectory(dir);
        var tmp = Path.Combine(dir, $".makaw-{Guid.NewGuid():N}.tmp");
        try
        {
            File.WriteAllText(tmp, content, new UTF8Encoding(encoderShouldEmitUTF8Identifier: false));
            File.Move(tmp, full, overwrite: true);
        }
        finally
        {
            try { if (File.Exists(tmp)) File.Delete(tmp); } catch { }
        }
    }

    [GeneratedRegex(@"<[^>]+>")]
    private static partial Regex HtmlTagRegex();

    [GeneratedRegex(@"^(?:\[\d{1,3}:\d{2}(?:[.:]\d{1,3})?\]\s*)+")]
    private static partial Regex LeadingLrcTimestampRegex();

    [GeneratedRegex(@"^\[(?:ti|ar|al|by):", RegexOptions.Multiline | RegexOptions.IgnoreCase)]
    private static partial Regex MetadataTagRegex();
}

// ---------- 2. Cinema Online Subtitle Search & .vtt -> .srt Converter (WD-PARITY-ONLINESUB) ----------

internal sealed record OnlineSubtitleResult(
    string Title,
    string Language,
    string Format,
    string DownloadUrl,
    string Source,
    string? InlineContent = null)
{
    public string DisplayLabel => $"[{Language.ToUpperInvariant()} · {Format.ToUpperInvariant()}] {Title} ({Source})";
}

internal static partial class OnlineSubtitleService
{
    private const int MaxSubtitleDownloadBytes = 2 * 1024 * 1024;
    private static readonly HttpClient SubtitleHttp = CreateHttpClient();

    private static HttpClient CreateHttpClient()
    {
        var client = new HttpClient { Timeout = TimeSpan.FromSeconds(8) };
        client.DefaultRequestHeaders.UserAgent.Add(new ProductInfoHeaderValue("MakawDesktop", "3.7"));
        return client;
    }

    internal static string BuildSearchQuery(string videoPathOrName)
    {
        var fileName = Path.GetFileName(videoPathOrName ?? string.Empty);
        if (string.IsNullOrWhiteSpace(fileName)) return string.Empty;
        var meta = VideoTitleParser.Parse(fileName);
        if (!string.IsNullOrWhiteSpace(meta.EpisodeCode))
        {
            var baseName = !string.IsNullOrWhiteSpace(meta.SeriesName) ? meta.SeriesName : meta.CleanTitle;
            return $"{baseName} {meta.EpisodeCode}".Trim();
        }
        return meta.CleanTitle;
    }

    /// <summary>Converts WebVTT (.vtt) text into standard SubRip (.srt) numbered cues.</summary>
    internal static string ConvertVttToSrt(string? vtt)
    {
        if (string.IsNullOrWhiteSpace(vtt)) return string.Empty;

        var raw = vtt.TrimStart('\uFEFF').Replace("\r\n", "\n").Replace('\r', '\n');
        var blocks = raw.Split("\n\n", StringSplitOptions.RemoveEmptyEntries);
        var sb = new StringBuilder();
        var cueNum = 1;

        foreach (var block in blocks)
        {
            var lines = block.Split('\n', StringSplitOptions.RemoveEmptyEntries);
            if (lines.Length == 0) continue;

            var first = lines[0].Trim();
            if (first.StartsWith("WEBVTT", StringComparison.OrdinalIgnoreCase) ||
                first.StartsWith("NOTE", StringComparison.OrdinalIgnoreCase) ||
                first.StartsWith("STYLE", StringComparison.OrdinalIgnoreCase) ||
                first.StartsWith("REGION", StringComparison.OrdinalIgnoreCase))
            {
                continue;
            }

            var arrowIdx = Array.FindIndex(lines, l => l.Contains("-->", StringComparison.Ordinal));
            if (arrowIdx < 0 || arrowIdx + 1 >= lines.Length) continue;

            if (!TryFormatSrtRange(lines[arrowIdx], out var srtRange)) continue;

            var bodyLines = lines
                .Skip(arrowIdx + 1)
                .Select(l => VttInlineTagRegex().Replace(l, string.Empty).TrimEnd())
                .Where(l => !string.IsNullOrWhiteSpace(l))
                .ToArray();

            if (bodyLines.Length == 0) continue;

            sb.Append(cueNum++).AppendLine();
            sb.AppendLine(srtRange);
            foreach (var b in bodyLines) sb.AppendLine(b);
            sb.AppendLine();
        }

        return sb.ToString().TrimEnd() + (cueNum > 1 ? Environment.NewLine : string.Empty);
    }

    internal static string NormalizeToSrt(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw)) return string.Empty;
        var clean = raw.TrimStart('\uFEFF');
        if (clean.StartsWith("WEBVTT", StringComparison.OrdinalIgnoreCase) ||
            VttTimestampRegex().IsMatch(clean))
        {
            return ConvertVttToSrt(clean);
        }
        return clean.Replace("\r\n", "\n").Replace("\n", Environment.NewLine).TrimEnd() + Environment.NewLine;
    }

    internal static IReadOnlyList<OnlineSubtitleResult> ParseSearchResponseJson(string? json)
    {
        if (string.IsNullOrWhiteSpace(json)) return [];
        var list = new List<OnlineSubtitleResult>();
        using var doc = JsonDocument.Parse(json);
        var root = doc.RootElement;

        if (root.ValueKind == JsonValueKind.Array)
        {
            foreach (var item in root.EnumerateArray())
            {
                if (item.ValueKind != JsonValueKind.Object) continue;
                var title = GetStr(item, "title") ?? GetStr(item, "release") ?? "Subtitle";
                var lang = GetStr(item, "language") ?? "en";
                var fmt = GetStr(item, "format") ?? "srt";
                var url = GetStr(item, "url") ?? "";
                var content = GetStr(item, "content");
                list.Add(new OnlineSubtitleResult(title, lang, fmt, url, GetStr(item, "source") ?? "Catalog", content));
            }
            return list;
        }

        if (root.ValueKind == JsonValueKind.Object &&
            root.TryGetProperty("data", out var data) &&
            data.ValueKind == JsonValueKind.Array)
        {
            foreach (var entry in data.EnumerateArray())
            {
                if (entry.ValueKind != JsonValueKind.Object) continue;
                var attrs = entry.TryGetProperty("attributes", out var a) && a.ValueKind == JsonValueKind.Object ? a : entry;
                var title = GetStr(attrs, "release") ?? GetStr(attrs, "title") ?? "Subtitle";
                var lang = GetStr(attrs, "language") ?? "en";
                var url = GetStr(attrs, "url") ?? "";
                var fmt = "srt";
                if (attrs.TryGetProperty("files", out var files) && files.ValueKind == JsonValueKind.Array)
                {
                    foreach (var f in files.EnumerateArray())
                    {
                        var fn = GetStr(f, "file_name");
                        if (!string.IsNullOrWhiteSpace(fn))
                        {
                            title = fn;
                            if (fn.EndsWith(".vtt", StringComparison.OrdinalIgnoreCase)) fmt = "vtt";
                            break;
                        }
                    }
                }
                list.Add(new OnlineSubtitleResult(title, lang, fmt, url, "OpenSubtitles", GetStr(attrs, "content")));
            }
        }
        return list;
    }

    internal static async Task<(IReadOnlyList<OnlineSubtitleResult> Results, string Status)> SearchAsync(
        string query,
        string language,
        string? endpointOverride,
        CancellationToken cancellationToken)
    {
        if (string.IsNullOrWhiteSpace(query))
            return ([], "Enter a movie or episode title to search.");

        var lang = string.IsNullOrWhiteSpace(language) ? "en" : language.Trim().ToLowerInvariant();
        string targetUrl;
        if (!string.IsNullOrWhiteSpace(endpointOverride))
        {
            var sep = endpointOverride.Contains('?', StringComparison.Ordinal) ? "&" : "?";
            targetUrl = $"{endpointOverride.Trim()}{sep}query={Uri.EscapeDataString(query.Trim())}&languages={Uri.EscapeDataString(lang)}";
        }
        else
        {
            targetUrl = $"https://rest.opensubtitles.org/search/query-{Uri.EscapeDataString(query.Trim())}/sublanguageid-{Uri.EscapeDataString(lang)}";
        }

        if (!Uri.TryCreate(targetUrl, UriKind.Absolute, out var uri) ||
            (uri.Scheme != Uri.UriSchemeHttp && uri.Scheme != Uri.UriSchemeHttps))
        {
            return ([], "Subtitle endpoint must use HTTP or HTTPS.");
        }

        try
        {
            using var req = new HttpRequestMessage(HttpMethod.Get, uri);
            req.Headers.TryAddWithoutValidation("X-User-Agent", "MakawDesktop v3.7");
            using var resp = await SubtitleHttp.SendAsync(req, cancellationToken);
            if (!resp.IsSuccessStatusCode)
            {
                return ([], $"Online subtitle search returned HTTP {(int)resp.StatusCode}. Paste or convert .vtt/.srt below.");
            }
            var body = await resp.Content.ReadAsStringAsync(cancellationToken);
            var parsed = ParseSearchResponseJson(body);
            return (parsed, parsed.Count == 0
                ? "No online subtitles matched that query. Paste or convert a .vtt/.srt below."
                : $"Found {parsed.Count} subtitle result(s).");
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException or JsonException)
        {
            return ([], $"Online search unavailable ({ex.GetType().Name}). Paste or convert a .vtt/.srt below.");
        }
    }

    internal static async Task<string> FetchSubtitleContentAsync(OnlineSubtitleResult item, CancellationToken cancellationToken)
    {
        if (!string.IsNullOrWhiteSpace(item.InlineContent))
            return NormalizeToSrt(item.InlineContent);

        if (!Uri.TryCreate(item.DownloadUrl, UriKind.Absolute, out var uri) ||
            (uri.Scheme != Uri.UriSchemeHttp && uri.Scheme != Uri.UriSchemeHttps))
        {
            throw new ReaderException("Subtitle download URL is not a valid HTTP/HTTPS address.");
        }

        using var resp = await SubtitleHttp.GetAsync(uri, HttpCompletionOption.ResponseHeadersRead, cancellationToken);
        resp.EnsureSuccessStatusCode();
        var len = resp.Content.Headers.ContentLength;
        if (len is > MaxSubtitleDownloadBytes)
            throw new ReaderException("Subtitle file exceeds the 2 MB safety limit.");

        var bytes = await resp.Content.ReadAsByteArrayAsync(cancellationToken);
        if (bytes.Length > MaxSubtitleDownloadBytes)
            throw new ReaderException("Subtitle file exceeds the 2 MB safety limit.");

        return NormalizeToSrt(Encoding.UTF8.GetString(bytes));
    }

    internal static string SaveSiblingSubtitle(string videoPath, string content)
    {
        if (string.IsNullOrWhiteSpace(videoPath))
            throw new ReaderException("Open a video before saving a sibling subtitle file.");

        var outPath = Path.ChangeExtension(Path.GetFullPath(videoPath), ".srt");
        if (FileExclusionFilter.ShouldExclude(outPath))
            throw new ReaderException("Target subtitle path is excluded by Makaw privacy rules.");

        var normalized = NormalizeToSrt(content);
        LyricsCreatorService.AtomicWriteText(outPath, normalized);
        return outPath;
    }

    private static bool TryFormatSrtRange(string line, out string srtRange)
    {
        srtRange = string.Empty;
        var arrow = line.IndexOf("-->", StringComparison.Ordinal);
        if (arrow < 0) return false;

        var startRaw = line[..arrow].Trim();
        var rightAll = line[(arrow + 3)..].Trim();
        var space = rightAll.IndexOf(' ');
        var endRaw = space > 0 ? rightAll[..space] : rightAll;

        if (!TryFormatSrtTimestamp(startRaw, out var s) || !TryFormatSrtTimestamp(endRaw, out var e))
            return false;

        srtRange = $"{s} --> {e}";
        return true;
    }

    private static bool TryFormatSrtTimestamp(string raw, out string srtTimestamp)
    {
        srtTimestamp = string.Empty;
        var normalized = raw.Trim().Replace(',', '.');
        var parts = normalized.Split(':');
        if (parts.Length == 2) normalized = "00:" + normalized;
        else if (parts.Length != 3) return false;

        if (!TimeSpan.TryParseExact(
                normalized,
                [@"hh\:mm\:ss\.fff", @"h\:mm\:ss\.fff", @"hh\:mm\:ss\.ff", @"hh\:mm\:ss"],
                CultureInfo.InvariantCulture,
                out var ts))
        {
            return false;
        }

        var hours = (int)ts.TotalHours;
        srtTimestamp = $"{hours:D2}:{ts.Minutes:D2}:{ts.Seconds:D2},{ts.Milliseconds:D3}";
        return true;
    }

    private static string? GetStr(JsonElement el, string prop) =>
        el.TryGetProperty(prop, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;

    [GeneratedRegex(@"</?(?:c(?:\.[^>]*)?|v(?:\s+[^>]*)?|b|i|u|ruby|rt|lang)[^>]*>", RegexOptions.IgnoreCase)]
    private static partial Regex VttInlineTagRegex();

    [GeneratedRegex(@"\b\d{1,2}:\d{2}\.\d{3}\s*-->")]
    private static partial Regex VttTimestampRegex();
}

// ---------- 3. Compass Web Media Sniffer & Local FFmpeg Stitcher (WD-PARITY-SNIFFER) ----------

internal sealed record SniffedMediaStream(string Url, string Host, string Kind, string Extension, string DetectedUtc)
{
    public string DisplayLabel => $"[{Kind}] {Host} · {Extension}";
}

internal static class MediaSnifferService
{
    private static readonly Dictionary<string, string> MediaKinds = new(StringComparer.OrdinalIgnoreCase)
    {
        [".m3u8"] = "HLS Stream",
        [".mpd"] = "DASH Stream",
        [".mp4"] = "Video",
        [".webm"] = "Video",
        [".mkv"] = "Video",
        [".mov"] = "Video",
        [".mp3"] = "Audio",
        [".m4a"] = "Audio",
        [".aac"] = "Audio",
        [".ogg"] = "Audio",
        [".flac"] = "Audio",
        [".opus"] = "Audio",
    };

    /// <summary>Classifies an HTTP/HTTPS URL if it points to a supported stream or media asset.</summary>
    internal static SniffedMediaStream? TryClassifyMediaUrl(string? rawUrl)
    {
        if (string.IsNullOrWhiteSpace(rawUrl)) return null;
        if (!Uri.TryCreate(rawUrl.Trim(), UriKind.Absolute, out var uri)) return null;
        if (uri.Scheme != Uri.UriSchemeHttp && uri.Scheme != Uri.UriSchemeHttps) return null;

        var ext = Path.GetExtension(uri.AbsolutePath);
        if (string.IsNullOrEmpty(ext) || !MediaKinds.TryGetValue(ext, out var kind)) return null;

        return new SniffedMediaStream(
            uri.AbsoluteUri,
            string.IsNullOrEmpty(uri.IdnHost) ? "localhost" : uri.IdnHost,
            kind,
            ext.ToLowerInvariant(),
            DateTimeOffset.UtcNow.ToString("HH:mm:ss", CultureInfo.InvariantCulture));
    }

    internal static string? FindFfmpegPath()
    {
        var envOverride = Environment.GetEnvironmentVariable("MAKAW_FFMPEG_PATH");
        if (!string.IsNullOrWhiteSpace(envOverride) && File.Exists(envOverride))
            return Path.GetFullPath(envOverride);

        var pathEnv = Environment.GetEnvironmentVariable("PATH") ?? string.Empty;
        foreach (var dir in pathEnv.Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
        {
            try
            {
                var candidate = Path.Combine(dir, "ffmpeg.exe");
                if (File.Exists(candidate)) return candidate;
            }
            catch { }
        }

        var localApp = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        var progFiles = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);
        string[] known =
        [
            string.IsNullOrEmpty(localApp) ? "" : Path.Combine(localApp, "Makaw", "Tools", "ffmpeg.exe"),
            Path.Combine(AppContext.BaseDirectory, "Tools", "ffmpeg.exe"),
            @"D:\develop\makaw-tools\ffmpeg.exe",
            @"D:\Jellyfin\Server\ffmpeg.exe",
            string.IsNullOrEmpty(progFiles) ? "" : Path.Combine(progFiles, "Jellyfin", "Server", "ffmpeg.exe"),
            string.IsNullOrEmpty(localApp) ? "" : Path.Combine(localApp, "Microsoft", "WinGet", "Links", "ffmpeg.exe"),
        ];
        foreach (var candidate in known)
        {
            try
            {
                if (!string.IsNullOrEmpty(candidate) && File.Exists(candidate)) return candidate;
            }
            catch { }
        }
        return null;
    }

    internal static string[] BuildFfmpegStitchArguments(string streamUrl, string outputPath)
    {
        if (!Uri.TryCreate(streamUrl?.Trim(), UriKind.Absolute, out var uri) ||
            (uri.Scheme != Uri.UriSchemeHttp && uri.Scheme != Uri.UriSchemeHttps))
        {
            throw new ReaderException("Only HTTP or HTTPS stream URLs can be stitched.");
        }
        if (string.IsNullOrWhiteSpace(outputPath))
            throw new ReaderException("Choose an output file path.");

        var fullOut = Path.GetFullPath(outputPath);
        if (FileExclusionFilter.ShouldExclude(fullOut))
            throw new ReaderException("Output filename is excluded by Makaw privacy rules.");

        return ["-y", "-hide_banner", "-loglevel", "error", "-i", uri.AbsoluteUri, "-c", "copy", fullOut];
    }

    internal static async Task<(bool Ok, string Message)> RunFfmpegStitchAsync(
        string streamUrl,
        string outputPath,
        CancellationToken cancellationToken,
        string? ffmpegPathOverride = null)
    {
        var args = BuildFfmpegStitchArguments(streamUrl, outputPath);
        var ffmpeg = ffmpegPathOverride ?? FindFfmpegPath();
        if (string.IsNullOrEmpty(ffmpeg) || !File.Exists(ffmpeg))
        {
            return (false, "FFmpeg was not found on PATH. Install FFmpeg or copy the stream URL to download externally.");
        }

        var fullOut = Path.GetFullPath(outputPath);
        Directory.CreateDirectory(Path.GetDirectoryName(fullOut)!);

        var psi = new ProcessStartInfo(ffmpeg)
        {
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardError = true,
            RedirectStandardOutput = true,
        };
        foreach (var a in args) psi.ArgumentList.Add(a);

        using var proc = Process.Start(psi);
        if (proc is null)
            return (false, "Could not launch FFmpeg process.");

        using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeoutCts.CancelAfter(TimeSpan.FromSeconds(120));
        try
        {
            var errTask = proc.StandardError.ReadToEndAsync(timeoutCts.Token);
            await proc.WaitForExitAsync(timeoutCts.Token);
            var err = (await errTask).Trim();
            if (proc.ExitCode == 0 && File.Exists(fullOut))
            {
                return (true, $"Stitched media saved to {Path.GetFileName(fullOut)}");
            }
            return (false, string.IsNullOrEmpty(err) ? $"FFmpeg exited with code {proc.ExitCode}." : err);
        }
        catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
        {
            try { proc.Kill(entireProcessTree: true); } catch { }
            return (false, "FFmpeg stitch timed out after 120 seconds.");
        }
    }
}

// ---------- 4. Opt-In LAN Continuum & Cross-Device Handoff (WD-PARITY-LANHANDOFF / CONTINUUM) ----------

internal sealed record LanPeerInfo(
    string DeviceId,
    string DeviceName,
    string Platform,
    string Version,
    string BaseUrl,
    string LastSeenUtc)
{
    public string DisplayLabel => $"{DeviceName} ({Platform} · {Version}) — {BaseUrl}";
}

internal sealed record LanHandoffPayload(
    string Kind,
    string Title,
    string Target,
    double PositionSeconds,
    string SenderDevice,
    string SentUtc)
{
    public string DisplayLabel => $"[{Kind}] {Title} · from {SenderDevice}";
}

internal sealed class LanContinuumHost : IDisposable
{
    internal const int DefaultUdpDiscoveryPort = 48731;
    private const int MaxPayloadBytes = 64 * 1024;
    private static readonly HttpClient HandoffHttp = new() { Timeout = TimeSpan.FromSeconds(5) };
    private static readonly HashSet<string> AllowedKinds = new(StringComparer.Ordinal)
    {
        "BrowserUrl", "MediaPosition", "DocumentNote", "ShellSnippet"
    };

    private HttpListener? _listener;
    private UdpClient? _udpClient;
    private CancellationTokenSource? _cts;
    private Task? _httpLoopTask;
    private Task? _udpLoopTask;
    private readonly Dictionary<string, LanPeerInfo> _peers = new(StringComparer.OrdinalIgnoreCase);

    internal string DeviceId { get; } = Guid.NewGuid().ToString("N")[..12];
    internal string DeviceName { get; } = Environment.MachineName;
    internal bool IsRunning { get; private set; }
    internal int HttpPort { get; private set; }
    internal string LocalBaseUrl => HttpPort > 0 ? $"http://127.0.0.1:{HttpPort}" : "";
    internal IReadOnlyList<LanPeerInfo> Peers
    {
        get { lock (_peers) return _peers.Values.OrderBy(p => p.DeviceName, StringComparer.OrdinalIgnoreCase).ToArray(); }
    }

    internal event Action<LanHandoffPayload>? HandoffReceived;
    internal event Action? PeersChanged;

    internal static (bool Valid, string Error) ValidatePayload(LanHandoffPayload? payload)
    {
        if (payload is null) return (false, "Missing payload.");
        if (string.IsNullOrWhiteSpace(payload.Kind) || !AllowedKinds.Contains(payload.Kind))
            return (false, "Unsupported handoff kind.");
        if (string.IsNullOrWhiteSpace(payload.Target) || payload.Target.Length > 4096)
            return (false, "Handoff target must be 1..4096 characters.");
        if (double.IsNaN(payload.PositionSeconds) || double.IsInfinity(payload.PositionSeconds) || payload.PositionSeconds < 0)
            return (false, "Invalid playback position.");

        if (payload.Kind == "BrowserUrl")
        {
            if (ReaderLinkHelper.SanitizeExternalUrl(payload.Target) is null)
                return (false, "BrowserUrl handoffs require an HTTP or HTTPS URL.");
        }
        else if (payload.Kind == "MediaPosition")
        {
            if (FileExclusionFilter.ShouldExclude(payload.Target))
                return (false, "Media target is excluded by Makaw privacy rules.");
        }

        return (true, string.Empty);
    }

    /// <summary>Starts the opt-in local HTTP handoff receiver (loopback, zero elevation) and optional UDP LAN beacon.</summary>
    internal void Start(int preferredHttpPort = 0, bool enableUdpBeacon = true, int udpPort = DefaultUdpDiscoveryPort)
    {
        if (IsRunning) return;

        var port = preferredHttpPort > 0 ? preferredHttpPort : AllocateLoopbackPort();
        var listener = new HttpListener();
        listener.Prefixes.Add($"http://127.0.0.1:{port}/");
        listener.Start();

        _listener = listener;
        HttpPort = port;
        _cts = new CancellationTokenSource();
        IsRunning = true;

        var token = _cts.Token;
        _httpLoopTask = Task.Run(() => ListenHttpAsync(listener, token), token);

        if (enableUdpBeacon)
        {
            TryStartUdpBeacon(udpPort, token);
        }
    }

    private void TryStartUdpBeacon(int udpPort, CancellationToken token)
    {
        try
        {
            var udp = new UdpClient();
            udp.Client.SetSocketOption(SocketOptionLevel.Socket, SocketOptionName.ReuseAddress, true);
            udp.Client.Bind(new IPEndPoint(IPAddress.Any, udpPort));
            udp.EnableBroadcast = true;
            _udpClient = udp;
            _udpLoopTask = Task.Run(() => RunUdpBeaconAsync(udp, udpPort, token), token);
        }
        catch
        {
            // UDP LAN broadcast is best-effort; HTTP loopback/direct peer handoff continues without failure.
            try { _udpClient?.Dispose(); } catch { }
            _udpClient = null;
        }
    }

    private async Task RunUdpBeaconAsync(UdpClient udp, int udpPort, CancellationToken token)
    {
        var receiveTask = Task.Run(async () =>
        {
            while (!token.IsCancellationRequested)
            {
                try
                {
                    var res = await udp.ReceiveAsync(token);
                    var json = Encoding.UTF8.GetString(res.Buffer);
                    var peer = JsonSerializer.Deserialize<LanPeerInfo>(json);
                    if (peer is not null &&
                        !string.Equals(peer.DeviceId, DeviceId, StringComparison.Ordinal) &&
                        ReaderLinkHelper.SanitizeExternalUrl(peer.BaseUrl) is not null)
                    {
                        var updated = peer with { LastSeenUtc = DateTimeOffset.UtcNow.ToString("HH:mm:ss", CultureInfo.InvariantCulture) };
                        lock (_peers) { _peers[peer.DeviceId] = updated; }
                        PeersChanged?.Invoke();
                    }
                }
                catch (OperationCanceledException) { break; }
                catch { await Task.Delay(500, token).ConfigureAwait(false); }
            }
        }, token);

        try
        {
            while (!token.IsCancellationRequested)
            {
                var beacon = new LanPeerInfo(
                    DeviceId,
                    DeviceName,
                    "Windows",
                    "3.7.0",
                    LocalBaseUrl,
                    DateTimeOffset.UtcNow.ToString("HH:mm:ss", CultureInfo.InvariantCulture));
                var bytes = Encoding.UTF8.GetBytes(JsonSerializer.Serialize(beacon));
                try
                {
                    await udp.SendAsync(bytes, new IPEndPoint(IPAddress.Broadcast, udpPort), token);
                }
                catch { }
                await Task.Delay(TimeSpan.FromSeconds(5), token);
            }
        }
        catch (OperationCanceledException) { }
        finally
        {
            try { await receiveTask; } catch { }
        }
    }

    private async Task ListenHttpAsync(HttpListener listener, CancellationToken token)
    {
        while (!token.IsCancellationRequested && listener.IsListening)
        {
            HttpListenerContext ctx;
            try
            {
                ctx = await listener.GetContextAsync();
            }
            catch (Exception ex) when (ex is HttpListenerException or ObjectDisposedException or InvalidOperationException)
            {
                break;
            }
            _ = Task.Run(() => HandleRequestAsync(ctx), CancellationToken.None);
        }
    }

    private async Task HandleRequestAsync(HttpListenerContext ctx)
    {
        var req = ctx.Request;
        var resp = ctx.Response;
        try
        {
            var path = req.Url?.AbsolutePath ?? "/";
            if (req.HttpMethod == "GET" && path == "/ping")
            {
                var info = new LanPeerInfo(
                    DeviceId,
                    DeviceName,
                    "Windows",
                    "3.7.0",
                    LocalBaseUrl,
                    DateTimeOffset.UtcNow.ToString("HH:mm:ss", CultureInfo.InvariantCulture));
                await WriteJsonAsync(resp, 200, JsonSerializer.Serialize(info));
                return;
            }

            if (req.HttpMethod == "POST" && path == "/handoff")
            {
                if (req.ContentLength64 > MaxPayloadBytes)
                {
                    await WriteJsonAsync(resp, 413, "{\"error\":\"Payload too large\"}");
                    return;
                }
                using var ms = new MemoryStream();
                var buffer = new byte[4096];
                var total = 0;
                int read;
                while ((read = await req.InputStream.ReadAsync(buffer)) > 0)
                {
                    total += read;
                    if (total > MaxPayloadBytes)
                    {
                        await WriteJsonAsync(resp, 413, "{\"error\":\"Payload too large\"}");
                        return;
                    }
                    ms.Write(buffer, 0, read);
                }

                LanHandoffPayload? payload;
                try
                {
                    payload = JsonSerializer.Deserialize<LanHandoffPayload>(ms.ToArray(), new JsonSerializerOptions
                    {
                        PropertyNameCaseInsensitive = true,
                    });
                }
                catch (JsonException)
                {
                    await WriteJsonAsync(resp, 400, "{\"error\":\"Malformed JSON\"}");
                    return;
                }

                var (valid, error) = ValidatePayload(payload);
                if (!valid || payload is null)
                {
                    await WriteJsonAsync(resp, 400, JsonSerializer.Serialize(new { error }));
                    return;
                }

                var normalized = payload with
                {
                    Title = string.IsNullOrWhiteSpace(payload.Title) ? payload.Kind : payload.Title.Trim(),
                    SenderDevice = string.IsNullOrWhiteSpace(payload.SenderDevice) ? "LAN Peer" : payload.SenderDevice.Trim(),
                    SentUtc = string.IsNullOrWhiteSpace(payload.SentUtc)
                        ? DateTimeOffset.UtcNow.ToString("HH:mm:ss", CultureInfo.InvariantCulture)
                        : payload.SentUtc,
                };
                HandoffReceived?.Invoke(normalized);
                await WriteJsonAsync(resp, 202, "{\"accepted\":true,\"approvalRequired\":true}");
                return;
            }

            await WriteJsonAsync(resp, 404, "{\"error\":\"Not found\"}");
        }
        catch
        {
            try { resp.StatusCode = 500; resp.Close(); } catch { }
        }
    }

    internal static async Task<LanPeerInfo?> ProbePeerAsync(string peerBaseUrl, CancellationToken cancellationToken)
    {
        if (ReaderLinkHelper.SanitizeExternalUrl(peerBaseUrl) is not { } safeBase) return null;
        var target = safeBase.TrimEnd('/') + "/ping";
        try
        {
            using var cts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            cts.CancelAfter(TimeSpan.FromSeconds(3));
            var json = await HandoffHttp.GetStringAsync(target, cts.Token);
            return JsonSerializer.Deserialize<LanPeerInfo>(json, new JsonSerializerOptions { PropertyNameCaseInsensitive = true });
        }
        catch
        {
            return null;
        }
    }

    internal static async Task<(bool Ok, string Message)> SendHandoffAsync(
        string peerBaseUrl,
        LanHandoffPayload payload,
        CancellationToken cancellationToken)
    {
        if (ReaderLinkHelper.SanitizeExternalUrl(peerBaseUrl) is not { } safeBase)
            return (false, "Peer URL must use HTTP or HTTPS (e.g. http://127.0.0.1:48732).");

        var (valid, err) = ValidatePayload(payload);
        if (!valid) return (false, err);

        var target = safeBase.TrimEnd('/') + "/handoff";
        try
        {
            var json = JsonSerializer.Serialize(payload);
            using var content = new StringContent(json, Encoding.UTF8, "application/json");
            using var resp = await HandoffHttp.PostAsync(target, content, cancellationToken);
            if (resp.IsSuccessStatusCode)
            {
                return (true, $"Sent {payload.Kind} handoff to {safeBase} (awaiting approval on peer).");
            }
            var body = await resp.Content.ReadAsStringAsync(cancellationToken);
            return (false, $"Peer returned HTTP {(int)resp.StatusCode}: {body}");
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException)
        {
            return (false, $"Could not reach peer ({ex.Message}).");
        }
    }

    private static async Task WriteJsonAsync(HttpListenerResponse resp, int statusCode, string json)
    {
        var bytes = Encoding.UTF8.GetBytes(json);
        resp.StatusCode = statusCode;
        resp.ContentType = "application/json; charset=utf-8";
        resp.ContentLength64 = bytes.Length;
        await resp.OutputStream.WriteAsync(bytes);
        resp.Close();
    }

    private static int AllocateLoopbackPort()
    {
        using var tcp = new TcpListener(IPAddress.Loopback, 0);
        tcp.Start();
        return ((IPEndPoint)tcp.LocalEndpoint).Port;
    }

    internal void Stop()
    {
        if (!IsRunning && _listener is null && _udpClient is null) return;
        IsRunning = false;
        HttpPort = 0;
        try { _cts?.Cancel(); } catch { }
        try { _listener?.Stop(); } catch { }
        try { _listener?.Close(); } catch { }
        try { _udpClient?.Close(); } catch { }
        try { _udpClient?.Dispose(); } catch { }
        _listener = null;
        _udpClient = null;
        _cts?.Dispose();
        _cts = null;
    }

    public void Dispose() => Stop();
}
