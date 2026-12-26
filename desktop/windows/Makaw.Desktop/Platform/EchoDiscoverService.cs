using System.Diagnostics;
using System.Globalization;
using System.Net;
using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

internal enum EchoTrackAvailability
{
    FreeMp3Download,
    TranscodeToMp3,
    YouTubeExtractable,
    InLocalLibrary,
    Preview30sOnly,
}

internal enum EchoDownloadJobStatus
{
    Queued,
    Downloading,
    Transcoding,
    Tagging,
    Paused,
    Completed,
    SkippedExisting,
    Failed,
    Cancelled,
}

internal sealed record EchoCatalogTrack(
    string Id,
    string Title,
    string Artist,
    string Album,
    string Genre,
    int Year,
    int DurationSeconds,
    string SourceName,
    string? CoverArtUrl,
    string? PreviewUrl,
    string? DownloadUrl,
    string? SourceFormat,
    EchoTrackAvailability Availability,
    string? ResolvedLocalPath = null,
    bool IsDownloaded = false,
    string? VideoId = null,
    string? PageUrl = null,
    string? SearchQueryFallback = null)
{
    [JsonIgnore]
    public string SubtitleLabel => string.IsNullOrWhiteSpace(Album) ? Artist : $"{Artist} · {Album}";

    [JsonIgnore]
    public string DurationLabel => DurationSeconds > 0
        ? $"{DurationSeconds / 60}:{DurationSeconds % 60:00}"
        : "—";

    [JsonIgnore]
    public bool IsInLocalLibrary => !string.IsNullOrWhiteSpace(ResolvedLocalPath);

    [JsonIgnore]
    public bool HasExtractionSource =>
        !string.IsNullOrWhiteSpace(VideoId) ||
        !string.IsNullOrWhiteSpace(PageUrl) ||
        !string.IsNullOrWhiteSpace(SearchQueryFallback);

    [JsonIgnore]
    public string AvailabilityBadge => IsDownloaded
        ? "Downloaded ✓"
        : Availability switch
        {
            EchoTrackAvailability.InLocalLibrary => "In Library ✓",
            EchoTrackAvailability.FreeMp3Download => IsInLocalLibrary ? "Full MP3 · In Library ✓" : "Full MP3 ✓",
            EchoTrackAvailability.TranscodeToMp3 => IsInLocalLibrary ? "Audio → MP3 · In Library ✓" : "Audio → MP3",
            EchoTrackAvailability.YouTubeExtractable => MediaEngineLocator.IsYtDlpAvailable
                ? "MP3 / Video ✓"
                : "YouTube · Setup Engine",
            _ => !string.IsNullOrWhiteSpace(PreviewUrl) && string.Equals(SourceName, "Audius", StringComparison.OrdinalIgnoreCase)
                ? "Full Stream"
                : HasExtractionSource && MediaEngineLocator.IsYtDlpAvailable
                    ? (!string.IsNullOrWhiteSpace(PreviewUrl) ? "30s Preview · MP3 ✓" : "Chart · MP3 ✓")
                    : (!string.IsNullOrWhiteSpace(PreviewUrl) ? "30s Preview" : "Chart Entry"),
        };

    [JsonIgnore]
    public bool CanDownloadMp3 =>
        ((Availability is EchoTrackAvailability.FreeMp3Download or EchoTrackAvailability.TranscodeToMp3) &&
         !string.IsNullOrWhiteSpace(DownloadUrl)) ||
        (HasExtractionSource && MediaEngineLocator.IsYtDlpAvailable) ||
        Availability == EchoTrackAvailability.YouTubeExtractable;
}

internal sealed record EchoDownloadFormatOption(
    string Id,
    string Section,
    string Title,
    string Subtitle,
    bool IsVideo,
    int BitrateKbps,
    int MaxVideoHeight,
    string Extension)
{
    internal static readonly IReadOnlyList<EchoDownloadFormatOption> Presets =
    [
        new("mp3-128", "Music", "Classic MP3 (128K)", "Supports Bluetooth speakers, phones, car stereos, smartwatches, etc", false, 128, 0, ".mp3"),
        new("mp3-160", "Music", "Classic MP3 (160K)", "Default balanced MP3 for mobile, car & desktop", false, 160, 0, ".mp3"),
        new("mp3-320", "Music", "Classic MP3 (320K)", "Studio High · Maximum MP3 clarity", false, 320, 0, ".mp3"),
        new("m4a-fast", "Music", "Fast Audio (M4A)", "Native audio stream · Instant download", false, 160, 0, ".m4a"),
        new("vid-360", "Video", "Fast (360p)", "Normal quality for quick play", true, 160, 360, ".mp4"),
        new("vid-480", "Video", "Standard (480p)", "Crisp standard video", true, 160, 480, ".mp4"),
        new("vid-720", "Video", "HD (720p)", "High-definition MP4 video", true, 192, 720, ".mp4"),
        new("vid-1080", "Video", "Full HD (1080p)", "Maximum clarity MP4 video", true, 192, 1080, ".mp4"),
    ];

    public string EstimateSizeLabel(int durationSeconds)
    {
        var sec = durationSeconds > 0 ? durationSeconds : 210;
        double mb = IsVideo
            ? MaxVideoHeight switch
            {
                <= 360 => sec * 0.065,
                <= 480 => sec * 0.11,
                <= 720 => sec * 0.22,
                _ => sec * 0.42,
            }
            : sec * (BitrateKbps / 8.0) / 1024.0;
        return $"~{Math.Max(0.4, mb):0.1} MB";
    }
}

internal sealed record EchoCuratedPlaylist(
    string Id,
    string Title,
    string Subtitle,
    string Category,
    string Region,
    string SourceName,
    string? CoverArtUrl,
    bool SupportsFullMp3,
    IReadOnlyList<EchoCatalogTrack> Tracks)
{
    [JsonIgnore]
    public string TrackCountBadge => Tracks.Count == 1 ? "1 track" : $"{Tracks.Count} tracks";

    [JsonIgnore]
    public int DownloadableCount => Tracks.Count(t => t.CanDownloadMp3);

    [JsonIgnore]
    public string SourceBadge => SupportsFullMp3 || DownloadableCount > 0
        ? $"{SourceName} · {DownloadableCount} MP3"
        : $"{SourceName} · Charts & Previews";
}

internal sealed record EchoDiscoverCacheSnapshot(
    DateTimeOffset FetchedAtUtc,
    string Region,
    IReadOnlyList<EchoCuratedPlaylist> Playlists);

internal sealed record EchoSelfHostedSourceConfig(
    string ServerUrl,
    string Username,
    string ApiTokenOrPassword,
    string Kind,
    string? CustomCatalogJsonUrl);

internal sealed class EchoDownloadJob
{
    public string JobId { get; init; } = Guid.NewGuid().ToString("N");
    public string PlaylistId { get; init; } = "";
    public string PlaylistTitle { get; init; } = "";
    public int TrackIndex { get; init; }
    public EchoCatalogTrack Track { get; init; } = default!;
    public string DestinationFolder { get; init; } = "";
    public string DestinationPath { get; set; } = "";
    public int TargetBitrateKbps { get; init; } = 192;
    public bool IsVideo { get; init; }
    public int MaxVideoHeight { get; init; }
    public string TargetExtension { get; init; } = ".mp3";
    public EchoDownloadJobStatus Status { get; set; } = EchoDownloadJobStatus.Queued;
    public long BytesReceived { get; set; }
    public long TotalBytes { get; set; }
    public string? ETag { get; set; }
    public string? ErrorMessage { get; set; }
    public string? Notice { get; set; }
    public DateTimeOffset CreatedUtc { get; init; } = DateTimeOffset.UtcNow;
    public DateTimeOffset? CompletedUtc { get; set; }

    [JsonIgnore]
    public string TrackHeader => $"{TrackIndex:00}. {Track.Title}";

    [JsonIgnore]
    public string TrackMeta => $"{Track.Artist} · {PlaylistTitle}";

    [JsonIgnore]
    public string StatusBadge => Status switch
    {
        EchoDownloadJobStatus.Completed => IsVideo ? "MP4 Ready" : (TargetExtension == ".m4a" ? "M4A Ready" : "MP3 Ready"),
        EchoDownloadJobStatus.SkippedExisting => "Existing ✓",
        EchoDownloadJobStatus.Downloading => "Downloading…",
        EchoDownloadJobStatus.Transcoding => IsVideo ? "Muxing MP4…" : "Converting MP3…",
        EchoDownloadJobStatus.Tagging => "Tagging ID3…",
        EchoDownloadJobStatus.Paused => "Paused",
        EchoDownloadJobStatus.Failed => "Failed",
        EchoDownloadJobStatus.Cancelled => "Cancelled",
        _ => "Queued",
    };

    [JsonIgnore]
    public string ProgressLabel
    {
        get
        {
            if (!string.IsNullOrWhiteSpace(ErrorMessage) && Status == EchoDownloadJobStatus.Failed)
                return ErrorMessage!;
            if (!string.IsNullOrWhiteSpace(Notice))
                return Notice!;
            if (TotalBytes > 0)
            {
                var pct = (int)Math.Clamp(BytesReceived * 100.0 / TotalBytes, 0, 100);
                return $"{pct}% · {FormatBytes(BytesReceived)} / {FormatBytes(TotalBytes)}";
            }
            if (BytesReceived > 0) return FormatBytes(BytesReceived);
            return $"{TargetBitrateKbps} kbps";
        }
    }

    private static string FormatBytes(long bytes) => bytes switch
    {
        >= 1024 * 1024 => $"{bytes / (1024.0 * 1024.0):F1} MB",
        >= 1024 => $"{bytes / 1024.0:F0} KB",
        _ => $"{bytes} B",
    };
}

internal interface IEchoCatalogProvider
{
    string SourceId { get; }
    string DisplayName { get; }
    bool SupportsFullMp3 { get; }
    Task<IReadOnlyList<EchoCuratedPlaylist>> FetchAsync(string region, HttpClient http, CancellationToken ct);
}

internal static class EchoSelfHostedConfigStore
{
    private const string FileName = "echo-sources.dpapi";

    internal static EchoSelfHostedSourceConfig? Load(string profilePath)
    {
        if (string.IsNullOrWhiteSpace(profilePath)) return null;
        try
        {
            var path = Path.Combine(profilePath, FileName);
            if (!File.Exists(path)) return null;
            var protectedBytes = File.ReadAllBytes(path);
            var plain = PrivacyDpapi.UnprotectBytes(protectedBytes);
            return JsonSerializer.Deserialize<EchoSelfHostedSourceConfig>(plain);
        }
        catch { return null; }
    }

    internal static void Save(string profilePath, EchoSelfHostedSourceConfig config)
    {
        if (string.IsNullOrWhiteSpace(profilePath)) return;
        Directory.CreateDirectory(profilePath);
        var path = Path.Combine(profilePath, FileName);
        var plain = JsonSerializer.SerializeToUtf8Bytes(config);
        var encrypted = PrivacyDpapi.ProtectBytes(plain);
        var tmp = path + ".tmp";
        File.WriteAllBytes(tmp, encrypted);
        File.Move(tmp, path, overwrite: true);
    }

    internal static void Clear(string profilePath)
    {
        if (string.IsNullOrWhiteSpace(profilePath)) return;
        try
        {
            var path = Path.Combine(profilePath, FileName);
            if (File.Exists(path)) File.Delete(path);
        }
        catch { }
    }
}

internal sealed class DeezerChartCatalogProvider : IEchoCatalogProvider
{
    public string SourceId => "deezer";
    public string DisplayName => "Deezer Public Charts";
    public bool SupportsFullMp3 => false;

    public async Task<IReadOnlyList<EchoCuratedPlaylist>> FetchAsync(string region, HttpClient http, CancellationToken ct)
    {
        try
        {
            using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct);
            linked.CancelAfter(TimeSpan.FromSeconds(7));
            using var resp = await http.GetAsync("https://api.deezer.com/chart/0", linked.Token);
            if (!resp.IsSuccessStatusCode) return [];
            using var stream = await resp.Content.ReadAsStreamAsync(linked.Token);
            using var doc = await JsonDocument.ParseAsync(stream, cancellationToken: linked.Token);

            var list = new List<EchoCuratedPlaylist>();
            if (doc.RootElement.TryGetProperty("tracks", out var tracksNode) &&
                tracksNode.TryGetProperty("data", out var trackArr) &&
                trackArr.ValueKind == JsonValueKind.Array)
            {
                var tracks = new List<EchoCatalogTrack>();
                foreach (var item in trackArr.EnumerateArray())
                {
                    if (tracks.Count >= 25) break;
                    var t = ParseDeezerTrack(item);
                    if (t is not null) tracks.Add(t);
                }
                if (tracks.Count > 0)
                {
                    list.Add(new EchoCuratedPlaylist(
                        "deezer-chart-top",
                        "Top 25 Trending Charts",
                        "Live chart rankings with 30-second previews · Deezer Public API",
                        "Trending",
                        region,
                        DisplayName,
                        tracks[0].CoverArtUrl,
                        SupportsFullMp3: false,
                        tracks));
                }
            }

            if (doc.RootElement.TryGetProperty("playlists", out var plNode) &&
                plNode.TryGetProperty("data", out var plArr) &&
                plArr.ValueKind == JsonValueKind.Array)
            {
                var count = 0;
                foreach (var pl in plArr.EnumerateArray())
                {
                    if (count >= 2) break;
                    var id = pl.TryGetProperty("id", out var idEl) ? idEl.ToString() : "";
                    var title = pl.TryGetProperty("title", out var tEl) ? tEl.GetString() ?? "" : "";
                    var picture = pl.TryGetProperty("picture_medium", out var pEl) ? pEl.GetString() : null;
                    if (string.IsNullOrWhiteSpace(id) || string.IsNullOrWhiteSpace(title)) continue;
                    var tracks = await FetchPlaylistTracksAsync(id, http, linked.Token);
                    if (tracks.Count > 0)
                    {
                        list.Add(new EchoCuratedPlaylist(
                            $"deezer-pl-{id}",
                            title,
                            "Editorial chart playlist · 30s previews & Library matching",
                            "Trending",
                            region,
                            DisplayName,
                            picture,
                            SupportsFullMp3: false,
                            tracks));
                        count++;
                    }
                }
            }

            // Android parity (db76dc0): /chart/0/tracks returns the flat data[]
            // shape. Fall back to it when the nested /chart/0 payload is empty.
            if (list.Count == 0)
            {
                try
                {
                    using var flatResp = await http.GetAsync("https://api.deezer.com/chart/0/tracks?limit=50", linked.Token);
                    if (flatResp.IsSuccessStatusCode)
                    {
                        using var flatStream = await flatResp.Content.ReadAsStreamAsync(linked.Token);
                        using var flatDoc = await JsonDocument.ParseAsync(flatStream, cancellationToken: linked.Token);
                        var flatTracks = ParseDeezerTrackArray(flatDoc.RootElement);
                        if (flatTracks.Count > 0)
                        {
                            list.Add(new EchoCuratedPlaylist(
                                "deezer-chart-top",
                                "Top 25 Trending Charts",
                                "Live chart rankings with 30-second previews · Deezer Public API",
                                "Trending",
                                region,
                                DisplayName,
                                flatTracks[0].CoverArtUrl,
                                SupportsFullMp3: false,
                                flatTracks));
                        }
                    }
                }
                catch { }
            }

            return list;
        }
        catch { return []; }
    }

    private async Task<List<EchoCatalogTrack>> FetchPlaylistTracksAsync(string playlistId, HttpClient http, CancellationToken ct)
    {
        var tracks = new List<EchoCatalogTrack>();
        try
        {
            using var resp = await http.GetAsync($"https://api.deezer.com/playlist/{Uri.EscapeDataString(playlistId)}/tracks?limit=15", ct);
            if (!resp.IsSuccessStatusCode) return tracks;
            using var stream = await resp.Content.ReadAsStreamAsync(ct);
            using var doc = await JsonDocument.ParseAsync(stream, cancellationToken: ct);
            if (doc.RootElement.TryGetProperty("data", out var arr) && arr.ValueKind == JsonValueKind.Array)
            {
                foreach (var item in arr.EnumerateArray())
                {
                    var t = ParseDeezerTrack(item);
                    if (t is not null) tracks.Add(t);
                }
            }
        }
        catch { }
        return tracks;
    }

    internal static async Task<IReadOnlyList<EchoCatalogTrack>> SearchTracksAsync(string query, HttpClient http, CancellationToken ct)
    {
        if (string.IsNullOrWhiteSpace(query)) return [];
        try
        {
            using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct);
            linked.CancelAfter(TimeSpan.FromSeconds(10));
            var url = $"https://api.deezer.com/search?q={Uri.EscapeDataString(query.Trim())}&limit=25";
            using var resp = await http.GetAsync(url, linked.Token);
            if (!resp.IsSuccessStatusCode) return [];
            using var stream = await resp.Content.ReadAsStreamAsync(linked.Token);
            using var doc = await JsonDocument.ParseAsync(stream, cancellationToken: linked.Token);
            return ParseDeezerTrackArray(doc.RootElement);
        }
        catch { return []; }
    }

    /// <summary>Parses Deezer track arrays from /chart/0 (nested tracks.data),
    /// /chart/0/tracks + /search (flat data[]). Shared by chart + search.</summary>
    internal static List<EchoCatalogTrack> ParseDeezerTrackArray(JsonElement root)
    {
        var tracks = new List<EchoCatalogTrack>();
        JsonElement arr;
        if (root.ValueKind != JsonValueKind.Object) return tracks;
        if (root.TryGetProperty("tracks", out var tracksNode) && tracksNode.ValueKind == JsonValueKind.Object &&
            tracksNode.TryGetProperty("data", out var nested) && nested.ValueKind == JsonValueKind.Array)
            arr = nested;
        else if (root.TryGetProperty("data", out var flat) && flat.ValueKind == JsonValueKind.Array)
            arr = flat;
        else
            return tracks;
        foreach (var item in arr.EnumerateArray())
        {
            var t = ParseDeezerTrack(item);
            if (t is not null) tracks.Add(t);
        }
        return tracks;
    }

    private static EchoCatalogTrack? ParseDeezerTrack(JsonElement item)
    {
        var title = item.TryGetProperty("title", out var tEl) ? tEl.GetString() : null;
        if (string.IsNullOrWhiteSpace(title)) return null;
        var id = item.TryGetProperty("id", out var idEl) ? idEl.ToString() : Guid.NewGuid().ToString("N");
        var artist = item.TryGetProperty("artist", out var aEl) && aEl.TryGetProperty("name", out var an)
            ? an.GetString() ?? "Unknown Artist" : "Unknown Artist";
        var album = item.TryGetProperty("album", out var alEl) && alEl.TryGetProperty("title", out var alt)
            ? alt.GetString() ?? "" : "";
        var cover = item.TryGetProperty("album", out var alEl2) && alEl2.TryGetProperty("cover_medium", out var cov)
            ? cov.GetString() : null;
        var duration = item.TryGetProperty("duration", out var dur) && dur.TryGetInt32(out var d) ? d : 30;
        var preview = item.TryGetProperty("preview", out var prev) ? prev.GetString() : null;

        return new EchoCatalogTrack(
            $"dz-{id}",
            title,
            artist,
            album,
            "",
            DateTime.UtcNow.Year,
            duration,
            "Deezer Public Charts",
            cover,
            preview,
            DownloadUrl: null,
            SourceFormat: null,
            EchoTrackAvailability.Preview30sOnly,
            SearchQueryFallback: $"{artist} {title} official music video");
    }
}

internal sealed class AppleRssChartProvider : IEchoCatalogProvider
{
    public string SourceId => "apple-rss";
    public string DisplayName => "Apple Music RSS Charts";
    public bool SupportsFullMp3 => false;

    public async Task<IReadOnlyList<EchoCuratedPlaylist>> FetchAsync(string region, HttpClient http, CancellationToken ct)
    {
        try
        {
            var country = region.ToUpperInvariant() switch
            {
                "NG" => "ng",
                "GB" => "gb",
                "CA" => "ca",
                "US" => "us",
                _ => "us",
            };
            using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct);
            linked.CancelAfter(TimeSpan.FromSeconds(7));
            var url = $"https://rss.marketingtools.apple.com/api/v2/{country}/music/most-played/25/songs.json";
            using var resp = await http.GetAsync(url, linked.Token);
            if (!resp.IsSuccessStatusCode) return [];
            using var stream = await resp.Content.ReadAsStreamAsync(linked.Token);
            using var doc = await JsonDocument.ParseAsync(stream, cancellationToken: linked.Token);
            if (!doc.RootElement.TryGetProperty("feed", out var feed) ||
                !feed.TryGetProperty("results", out var results) ||
                results.ValueKind != JsonValueKind.Array)
                return [];

            var tracks = new List<EchoCatalogTrack>();
            foreach (var item in results.EnumerateArray())
            {
                var id = item.TryGetProperty("id", out var idEl) ? idEl.GetString() ?? Guid.NewGuid().ToString("N") : Guid.NewGuid().ToString("N");
                var name = item.TryGetProperty("name", out var nEl) ? nEl.GetString() : null;
                var artist = item.TryGetProperty("artistName", out var aEl) ? aEl.GetString() : null;
                if (string.IsNullOrWhiteSpace(name) || string.IsNullOrWhiteSpace(artist)) continue;
                var art = item.TryGetProperty("artworkUrl100", out var artEl) ? artEl.GetString() : null;
                var genre = "";
                if (item.TryGetProperty("genres", out var gArr) && gArr.ValueKind == JsonValueKind.Array)
                {
                    foreach (var g in gArr.EnumerateArray())
                    {
                        if (g.TryGetProperty("name", out var gn)) { genre = gn.GetString() ?? ""; break; }
                    }
                }
                string? preview = null;
                if (item.TryGetProperty("previews", out var previews) && previews.ValueKind == JsonValueKind.Array && previews.GetArrayLength() > 0)
                {
                    var first = previews[0];
                    if (first.ValueKind == JsonValueKind.Object && first.TryGetProperty("url", out var pUrl))
                        preview = pUrl.GetString();
                }
                tracks.Add(new EchoCatalogTrack(
                    $"apple-{id}",
                    name,
                    artist,
                    "",
                    genre,
                    DateTime.UtcNow.Year,
                    0,
                    DisplayName,
                    art,
                    PreviewUrl: preview,
                    DownloadUrl: null,
                    SourceFormat: null,
                    EchoTrackAvailability.Preview30sOnly,
                    SearchQueryFallback: $"{artist} {name} official music video"));
            }
            if (tracks.Count == 0) return [];
            // Android parity (8eb353c): the marketing RSS carries no audio
            // previews; enrich each entry via the iTunes Search API
            // (official 30s preview clips + 600px artwork) so chart rows
            // are actually playable. Best-effort per track.
            tracks = await EnrichPreviewsAsync(tracks, http, ct);
            var regionLabel = string.IsNullOrWhiteSpace(region) ? "Global" : region.ToUpperInvariant();
            return
            [
                new EchoCuratedPlaylist(
                    $"apple-top-{country}",
                    $"Most Played Top 25 ({regionLabel})",
                    "Regional chart feed matched automatically against your local Echo Library",
                    region.Equals("NG", StringComparison.OrdinalIgnoreCase) ? "Afrobeats" : "Trending",
                    region,
                    DisplayName,
                    tracks[0].CoverArtUrl,
                    SupportsFullMp3: false,
                    tracks),
            ];
        }
        catch { return []; }
    }

    internal static async Task<IReadOnlyList<EchoCatalogTrack>> SearchTracksAsync(string query, HttpClient http, CancellationToken ct)
    {
        if (string.IsNullOrWhiteSpace(query)) return [];
        try
        {
            using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct);
            linked.CancelAfter(TimeSpan.FromSeconds(10));
            var url = $"https://itunes.apple.com/search?term={Uri.EscapeDataString(query.Trim())}&entity=song&limit=25";
            using var resp = await http.GetAsync(url, linked.Token);
            if (!resp.IsSuccessStatusCode) return [];
            using var stream = await resp.Content.ReadAsStreamAsync(linked.Token);
            using var doc = await JsonDocument.ParseAsync(stream, cancellationToken: linked.Token);
            return ParseITunesSearchTracks(doc.RootElement);
        }
        catch { return []; }
    }

    /// <summary>Parses iTunes Search API song results (previewUrl + artwork).</summary>
    internal static List<EchoCatalogTrack> ParseITunesSearchTracks(JsonElement root)
    {
        var tracks = new List<EchoCatalogTrack>();
        if (root.ValueKind != JsonValueKind.Object) return tracks;
        if (!root.TryGetProperty("results", out var results) || results.ValueKind != JsonValueKind.Array) return tracks;
        foreach (var item in results.EnumerateArray())
        {
            var title = item.TryGetProperty("trackName", out var tEl) ? tEl.GetString() : null;
            if (string.IsNullOrWhiteSpace(title)) continue;
            var artist = item.TryGetProperty("artistName", out var aEl) ? aEl.GetString() ?? "Unknown Artist" : "Unknown Artist";
            var album = item.TryGetProperty("collectionName", out var cEl) ? cEl.GetString() ?? "" : "";
            var genre = item.TryGetProperty("primaryGenreName", out var gEl) ? gEl.GetString() ?? "" : "";
            var artwork = item.TryGetProperty("artworkUrl100", out var artEl) ? artEl.GetString() : null;
            if (!string.IsNullOrEmpty(artwork))
                artwork = artwork.Replace("100x100bb.jpg", "600x600bb.jpg", StringComparison.OrdinalIgnoreCase);
            var year = 0;
            if (item.TryGetProperty("releaseDate", out var dEl) && dEl.GetString() is { Length: >= 4 } dateStr)
                int.TryParse(dateStr[..4], out year);
            var durMs = item.TryGetProperty("trackTimeMillis", out var msEl) && msEl.TryGetInt32(out var ms) ? ms : 0;
            var preview = item.TryGetProperty("previewUrl", out var pEl) ? pEl.GetString() : null;
            var trackId = item.TryGetProperty("trackId", out var idEl) ? idEl.ToString() : tracks.Count.ToString();
            tracks.Add(new EchoCatalogTrack(
                $"itunes-{trackId}",
                title,
                artist,
                album,
                genre,
                year,
                durMs / 1000,
                "Apple Music",
                artwork,
                preview,
                DownloadUrl: null,
                SourceFormat: null,
                EchoTrackAvailability.Preview30sOnly,
                SearchQueryFallback: $"{artist} {title} official music video"));
        }
        return tracks;
    }

    private static async Task<List<EchoCatalogTrack>> EnrichPreviewsAsync(List<EchoCatalogTrack> tracks, HttpClient http, CancellationToken ct)
    {
        var result = new List<EchoCatalogTrack>(tracks.Count);
        using var throttle = new SemaphoreSlim(4);
        var tasks = tracks.Select(async track =>
        {
            if (!string.IsNullOrWhiteSpace(track.PreviewUrl)) return track;
            await throttle.WaitAsync(ct);
            try
            {
                using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct);
                linked.CancelAfter(TimeSpan.FromSeconds(8));
                var url = $"https://itunes.apple.com/search?term={Uri.EscapeDataString($"{track.Title} {track.Artist}")}&entity=song&limit=1";
                using var resp = await http.GetAsync(url, linked.Token);
                if (!resp.IsSuccessStatusCode) return track;
                using var stream = await resp.Content.ReadAsStreamAsync(linked.Token);
                using var doc = await JsonDocument.ParseAsync(stream, cancellationToken: linked.Token);
                var found = ParseITunesSearchTracks(doc.RootElement);
                if (found.Count == 0) return track;
                var hit = found[0];
                return track with
                {
                    PreviewUrl = hit.PreviewUrl,
                    CoverArtUrl = hit.CoverArtUrl ?? track.CoverArtUrl,
                    DurationSeconds = track.DurationSeconds > 0 ? track.DurationSeconds : hit.DurationSeconds,
                    Genre = string.IsNullOrWhiteSpace(track.Genre) ? hit.Genre : track.Genre,
                    Year = track.Year > 0 && track.Year != DateTime.UtcNow.Year ? track.Year : hit.Year,
                };
            }
            catch { return track; }
            finally { throttle.Release(); }
        });
        result.AddRange(await Task.WhenAll(tasks));
        return result;
    }
}

internal sealed class AudiusDownloadableProvider : IEchoCatalogProvider
{
    public string SourceId => "audius";
    public string DisplayName => "Audius Free Music";
    public bool SupportsFullMp3 => true;

    public async Task<IReadOnlyList<EchoCuratedPlaylist>> FetchAsync(string region, HttpClient http, CancellationToken ct)
    {
        // Android parity (e07be07): Audius genre sections use the
        // trending?genre= taxonomy (Electronic/Rock/Pop/Jazz/Classical/
        // Ambient/Latin), not /search?genre=. Non-taxonomy labels such as
        // Hip-Hop fall back to track search in FetchGenreAsync.
        var feeds = new (string Id, string Title, string Subtitle, string Category, string Url)[]
        {
            ("audius-free-trending", "Audius Top Trending Free MP3s", "Full-length creator-authorized MP3 streams & downloads", "Free MP3 (CC)",
                "https://discoveryprovider.audius.co/v1/tracks/trending?app_name=Makaw&limit=25"),
            ("audius-electronic", "Audius Electronic & Dance", "Live independent electronic & house full MP3s", "Electronic",
                "https://discoveryprovider.audius.co/v1/tracks/trending?genre=Electronic&limit=25&app_name=Makaw"),
            ("audius-pop-rnb", "Audius Pop & Soul", "Fresh indie pop & soul full MP3s", "Pop",
                "https://discoveryprovider.audius.co/v1/tracks/trending?genre=Pop&limit=25&app_name=Makaw"),
        };

        using var throttle = new SemaphoreSlim(3);
        var tasks = feeds.Select(async feed =>
        {
            await throttle.WaitAsync(ct);
            try
            {
                var tracks = await FetchTracksUrlAsync(feed.Url, feed.Title, feed.Category, http, ct);
                if (tracks.Count == 0) return null;
                return new EchoCuratedPlaylist(
                    feed.Id,
                    feed.Title,
                    feed.Subtitle,
                    feed.Category,
                    region,
                    DisplayName,
                    tracks[0].CoverArtUrl,
                    SupportsFullMp3: true,
                    tracks);
            }
            catch { return null; }
            finally { throttle.Release(); }
        });

        var resolved = await Task.WhenAll(tasks);
        return resolved.Where(p => p is not null).Cast<EchoCuratedPlaylist>().ToArray();
    }

    internal static async Task<IReadOnlyList<EchoCatalogTrack>> SearchTracksAsync(string query, HttpClient http, CancellationToken ct)
    {
        if (string.IsNullOrWhiteSpace(query)) return [];
        var url = $"https://discoveryprovider.audius.co/v1/tracks/search?query={Uri.EscapeDataString(query.Trim())}&limit=25&app_name=Makaw";
        return await FetchTracksUrlAsync(url, "Audius Search", "Search", http, ct);
    }

    /// <summary>Audius genre taxonomy labels served by trending?genre=;
    /// other labels (Afrobeats, Amapiano, Hip-Hop…) use search + IA terms.</summary>
    internal static readonly IReadOnlySet<string> GenreTaxonomy = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
    {
        "Electronic", "Rock", "Pop", "Jazz", "Classical", "Ambient", "Latin",
    };

    /// <summary>Full-track genre section: Audius trending/search merged by
    /// <see cref="EchoDiscoverCatalogService.FetchGenreAsync"/> with IA.</summary>
    internal static async Task<List<EchoCatalogTrack>> FetchGenreTracksAsync(string genre, HttpClient http, CancellationToken ct)
    {
        if (GenreTaxonomy.Contains(genre))
        {
            var url = $"https://discoveryprovider.audius.co/v1/tracks/trending?genre={Uri.EscapeDataString(genre)}&limit=25&app_name=Makaw";
            return await FetchTracksUrlAsync(url, $"Audius · {genre}", "Genre", http, ct);
        }
        return [.. await SearchTracksAsync(genre, http, ct)];
    }

    private static async Task<List<EchoCatalogTrack>> FetchTracksUrlAsync(string url, string albumFallback, string genreFallback, HttpClient http, CancellationToken ct)
    {
        try
        {
            using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct);
            linked.CancelAfter(TimeSpan.FromSeconds(20));
            using var resp = await http.GetAsync(url, linked.Token);
            if (!resp.IsSuccessStatusCode) return [];
            using var stream = await resp.Content.ReadAsStreamAsync(linked.Token);
            using var doc = await JsonDocument.ParseAsync(stream, cancellationToken: linked.Token);
            if (!doc.RootElement.TryGetProperty("data", out var arr) || arr.ValueKind != JsonValueKind.Array)
                return [];

            return ParseTrendingTracks(doc.RootElement, albumFallback, genreFallback);
        }
        catch { return []; }
    }

    /// <summary>Parses Audius trending/search payloads (Android parseTrending
    /// parity): live flag is <c>is_downloadable</c> (older dumps used
    /// <c>downloadable</c>); <c>stream</c> is null or a {url} signed-CDN map —
    /// extract <c>url</c>, never stringify the object. Bare /stream and
    /// /download endpoints are 403-gated for some tracks, so only
    /// payload-signed URLs are used for playback; downloads fall back to
    /// the /download endpoint when no signed URL exists.</summary>
    internal static List<EchoCatalogTrack> ParseTrendingTracks(JsonElement root, string albumFallback = "", string genreFallback = "")
    {
        var tracks = new List<EchoCatalogTrack>();
        if (root.ValueKind != JsonValueKind.Object) return tracks;
        if (!root.TryGetProperty("data", out var arr) || arr.ValueKind != JsonValueKind.Array) return tracks;
        foreach (var item in arr.EnumerateArray())
        {
            var id = item.TryGetProperty("id", out var idEl) ? idEl.GetString() : null;
            var title = item.TryGetProperty("title", out var tEl) ? tEl.GetString() : null;
            var artist = item.TryGetProperty("user", out var uEl) && uEl.ValueKind == JsonValueKind.Object && uEl.TryGetProperty("name", out var un) ? un.GetString() : null;
            if (string.IsNullOrWhiteSpace(id) || string.IsNullOrWhiteSpace(title) || string.IsNullOrWhiteSpace(artist))
                continue;
            var genre = item.TryGetProperty("genre", out var gEl) && gEl.ValueKind == JsonValueKind.String && !string.IsNullOrWhiteSpace(gEl.GetString())
                ? gEl.GetString()! : genreFallback;
            var duration = item.TryGetProperty("duration", out var dEl) && dEl.TryGetInt32(out var d) ? d : 0;
            string? cover = null;
            if (item.TryGetProperty("artwork", out var aEl) && aEl.ValueKind == JsonValueKind.Object)
            {
                foreach (var size in new[] { "480x480", "1000x1000", "150x150" })
                {
                    if (aEl.TryGetProperty(size, out var covEl) && !string.IsNullOrWhiteSpace(covEl.GetString()))
                    {
                        cover = covEl.GetString();
                        break;
                    }
                }
            }
            var downloadable = (item.TryGetProperty("is_downloadable", out var dlEl) && dlEl.ValueKind == JsonValueKind.True) ||
                               (item.TryGetProperty("downloadable", out var dl2El) && dl2El.ValueKind == JsonValueKind.True);
            var streamable = !(item.TryGetProperty("is_streamable", out var stEl) && stEl.ValueKind == JsonValueKind.False);
            string? signedStream = null;
            if (item.TryGetProperty("stream", out var streamEl))
            {
                if (streamEl.ValueKind == JsonValueKind.Object && streamEl.TryGetProperty("url", out var urlEl))
                    signedStream = urlEl.GetString();
                else if (streamEl.ValueKind == JsonValueKind.String)
                    signedStream = streamEl.GetString();
                if (string.IsNullOrWhiteSpace(signedStream)) signedStream = null;
            }
            var downloadEndpoint = $"https://discoveryprovider.audius.co/v1/tracks/{Uri.EscapeDataString(id)}/download?app_name=Makaw";
            var year = 0;
            if (item.TryGetProperty("release_date", out var rEl) && rEl.GetString() is { Length: >= 4 } relStr)
                int.TryParse(relStr[..4], out year);
            tracks.Add(new EchoCatalogTrack(
                $"audius-{id}",
                title,
                artist,
                albumFallback,
                genre,
                year,
                duration,
                "Audius",
                cover,
                streamable ? signedStream : null,
                downloadable ? (signedStream ?? downloadEndpoint) : null,
                downloadable ? "mp3" : null,
                downloadable ? EchoTrackAvailability.FreeMp3Download : EchoTrackAvailability.Preview30sOnly));
        }
        return tracks;
    }
}

internal sealed class YouTubeCuratedCatalogProvider : IEchoCatalogProvider
{
    public string SourceId => "youtube";
    public string DisplayName => "YouTube Music Curated";
    public bool SupportsFullMp3 => MediaEngineLocator.IsYtDlpAvailable;

    private sealed record CuratedSeed(string Id, string Title, string Subtitle, string Category, string Query);

    public async Task<IReadOnlyList<EchoCuratedPlaylist>> FetchAsync(string region, HttpClient http, CancellationToken ct)
    {
        var gl = NormalizeGl(region);
        var seeds = BuildSeedsForRegion(region);
        using var throttle = new SemaphoreSlim(4);
        var tasks = seeds.Select(async seed =>
        {
            await throttle.WaitAsync(ct);
            try
            {
                var tracks = await SearchYouTubeInnerTubeAsync(seed.Query, gl, 15, http, ct);
                if (tracks.Count == 0) return null;
                return new EchoCuratedPlaylist(
                    seed.Id,
                    seed.Title,
                    seed.Subtitle,
                    seed.Category,
                    region,
                    DisplayName,
                    tracks[0].CoverArtUrl,
                    SupportsFullMp3: MediaEngineLocator.IsYtDlpAvailable,
                    tracks);
            }
            catch { return null; }
            finally { throttle.Release(); }
        });

        var resolved = await Task.WhenAll(tasks);
        var playlists = resolved.Where(p => p is not null).Cast<EchoCuratedPlaylist>().ToList();
        // Android parity: the Discover home also carries one real expanded
        // YouTube playlist per region category (fetchCatalogPlaylists).
        try
        {
            var catalog = await FetchCatalogPlaylistsAsync(region, http, ct);
            var seenIds = new HashSet<string>(playlists.Select(p => p.Id), StringComparer.OrdinalIgnoreCase);
            foreach (var pl in catalog)
            {
                if (seenIds.Add(pl.Id)) playlists.Add(pl);
            }
        }
        catch { }
        return playlists;
    }

    internal static async Task<EchoCuratedPlaylist?> SearchLiveAsync(string query, string region, HttpClient http, CancellationToken ct)
    {
        var clean = (query ?? "").Trim();
        if (clean.Length == 0) return null;
        var gl = NormalizeGl(region);

        // Support direct YouTube video URLs pasted into search bar
        var directVid = TryExtractYouTubeVideoId(clean);
        if (!string.IsNullOrEmpty(directVid))
        {
            var meta = await FetchYouTubeOEmbedAsync(directVid, http, ct);
            var url = $"https://www.youtube.com/watch?v={directVid}";
            var track = new EchoCatalogTrack(
                $"yt-{directVid}",
                meta.Title ?? $"YouTube Video ({directVid})",
                meta.Author ?? "YouTube",
                "Direct YouTube URL",
                "Trending",
                DateTime.UtcNow.Year,
                210,
                "YouTube",
                $"https://i.ytimg.com/vi/{directVid}/hqdefault.jpg",
                PreviewUrl: null,
                DownloadUrl: null,
                SourceFormat: "mp3",
                EchoTrackAvailability.YouTubeExtractable,
                VideoId: directVid,
                PageUrl: url);
            return new EchoCuratedPlaylist(
                $"yt-direct-{directVid}",
                track.Title,
                "Direct YouTube link ready for MP3 / MP4 download & playback",
                "Trending",
                region,
                "YouTube",
                track.CoverArtUrl,
                SupportsFullMp3: MediaEngineLocator.IsYtDlpAvailable,
                [track]);
        }

        // Cross-source search (Android searchDiscover parity): YouTube +
        // Deezer + Audius + iTunes. Every row is playable (30s preview for
        // commercial catalogs, full extract/stream where the source
        // allows) and downloadable where the source allows MP3 saving.
        var ytTracks = await SearchYouTubeInnerTubeAsync(clean, gl, 20, http, ct);
        var deezerHits = await DeezerChartCatalogProvider.SearchTracksAsync(clean, http, ct);
        var audiusHits = await AudiusDownloadableProvider.SearchTracksAsync(clean, http, ct);
        var itunesHits = await AppleRssChartProvider.SearchTracksAsync(clean, http, ct);
        var seenKeys = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var combined = new List<EchoCatalogTrack>();
        void AddHits(IEnumerable<EchoCatalogTrack> hits)
        {
            foreach (var hit in hits)
            {
                if (seenKeys.Add(EchoLibraryResolver.NormalizeMatchKey(hit.Artist, hit.Title)))
                    combined.Add(hit);
            }
        }
        AddHits(ytTracks);
        AddHits(deezerHits.Take(10));
        AddHits(audiusHits.Take(12));
        AddHits(itunesHits.Take(10));
        if (combined.Count == 0) return null;

        return new EchoCuratedPlaylist(
            $"search-{EchoPlaylistDownloadManager.SanitizeSegment(clean, "live")}",
            $"Search: {clean}",
            $"Live YouTube, Deezer, Audius & Apple results for \"{clean}\" · Play or download as MP3 / MP4",
            "Search",
            "Search",
            "Discover Search",
            combined[0].CoverArtUrl,
            SupportsFullMp3: combined.Any(t => t.CanDownloadMp3),
            combined);
    }

    private static string NormalizeGl(string region) => region.ToUpperInvariant() switch
    {
        "NG" or "US" or "GB" or "CA" => region.ToUpperInvariant(),
        _ => "US",
    };

    private static CuratedSeed[] BuildSeedsForRegion(string region)
    {
        var regional = region.ToUpperInvariant() switch
        {
            "NG" => new CuratedSeed[]
            {
                new("yt-ng-afrobeats", "Nigeria Top Afrobeats Hits", "Wizkid, Burna Boy, Rema, Asake, Davido & Lagos trending cuts", "Afrobeats", "Nigeria Afrobeats 2025 official music video hits"),
                new("yt-ng-amapiano", "Amapiano & Lagos Party Mix", "Trending Amapiano, street-hop & Afropop tracks", "Afrobeats", "Amapiano South Africa Nigeria 2025 official music video"),
                new("yt-ng-gospel", "Nigerian Gospel & Worship", "Live uplifting praise, worship & gospel hits", "Gospel", "Nigerian gospel worship songs 2025 official"),
            },
            "GB" => new CuratedSeed[]
            {
                new("yt-gb-top40", "UK Top 40 & Afroswing Hits", "Trending UK singles, grime & UK Afroswing tracks", "Trending", "UK Top 40 chart songs 2025 official music video"),
                new("yt-gb-rap", "UK Rap & Grime Essentials", "London drill, grime & UK hip-hop", "Hip-Hop", "UK rap grime 2025 official music video"),
            },
            "CA" => new CuratedSeed[]
            {
                new("yt-ca-top", "Canada Top Trending Songs", "Canadian Hot 100 & R&B/Pop chart cuts", "Trending", "Canada top music hits 2025 official music video"),
            },
            "US" => new CuratedSeed[]
            {
                new("yt-us-hot100", "US Billboard & Hot 100 Hits", "Trending US chart toppers across Pop & Hip-Hop", "Trending", "US Billboard Hot 100 songs 2025 official music video"),
                new("yt-us-hiphop", "US Hip-Hop & Trap Trending", "Current US hip-hop, R&B & melodic trap", "Hip-Hop", "US hip hop rap 2025 official music video"),
            },
            _ => new CuratedSeed[]
            {
                new("yt-global-hits", "Global Top 50 Music Hits", "Worldwide viral & chart-topping official tracks", "Trending", "Global top 50 songs 2025 official music video"),
                new("yt-global-afro", "Afrobeats Worldwide Hits", "Burna Boy, Tems, Ayra Starr, Rema & global Afrobeats", "Afrobeats", "Afrobeats hits 2025 official music video"),
            },
        };

        var universal = new CuratedSeed[]
        {
            new("yt-pop-anthems", "Trending Pop & Dance Anthems", "Global pop vocals & upbeat dance floor releases", "Pop", "Top pop hits 2025 official music video"),
            new("yt-hiphop-global", "Hip-Hop & Rap Essentials", "Current rap & hip-hop chart cuts", "Hip-Hop", "Best hip hop songs 2025 official music video"),
            new("yt-rnb-soul", "R&B & Soul Smooth Cuts", "Slow jams, neo-soul & contemporary R&B", "R&B", "Smooth R&B soul songs 2025 official music video"),
            new("yt-gospel-praise", "Gospel & Uplifting Praise", "Inspirational choir, contemporary gospel & worship", "Gospel", "Contemporary gospel praise worship songs official music video"),
            new("yt-edm-energy", "Electronic & House Energy", "Melodic house, synthwave & club sets", "Electronic", "Electronic house dance 2025 official music video"),
            new("yt-lofi-study", "Lo-Fi Beats & Deep Study", "Instrumental chillhop & focus sessions", "Lo-Fi", "Lofi hip hop beats instrumental study track"),
            new("yt-reggae-classics", "Reggae & Dancehall Classics", "Roots reggae, lovers rock & modern dancehall", "Reggae", "Reggae dancehall hits official music video"),
        };

        var merged = new List<CuratedSeed>(regional);
        foreach (var item in universal)
        {
            if (merged.Count >= 10) break;
            if (!merged.Any(x => x.Id == item.Id)) merged.Add(item);
        }
        return [.. merged];
    }

    private static async Task<List<EchoCatalogTrack>> SearchYouTubeInnerTubeAsync(
        string query,
        string glCode,
        int limit,
        HttpClient http,
        CancellationToken ct)
    {
        var tracks = new List<EchoCatalogTrack>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        try
        {
            using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct);
            linked.CancelAfter(TimeSpan.FromSeconds(15));
            var payload = JsonSerializer.Serialize(new
            {
                context = new
                {
                    client = new
                    {
                        clientName = "WEB",
                        clientVersion = "2.20250101.00.00",
                        hl = "en",
                        gl = glCode,
                    }
                },
                query,
            });
            using var req = new HttpRequestMessage(HttpMethod.Post, "https://www.youtube.com/youtubei/v1/search?prettyPrint=false")
            {
                Content = new StringContent(payload, Encoding.UTF8, "application/json"),
            };
            req.Headers.UserAgent.Clear();
            req.Headers.UserAgent.ParseAdd("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36");
            using var resp = await http.SendAsync(req, linked.Token);
            if (!resp.IsSuccessStatusCode) return tracks;

            using var stream = await resp.Content.ReadAsStreamAsync(linked.Token);
            using var doc = await JsonDocument.ParseAsync(stream, cancellationToken: linked.Token);
            ExtractVideoRenderers(doc.RootElement, tracks, seen, limit);
        }
        catch { }
        return tracks;
    }

    private static void ExtractVideoRenderers(JsonElement el, List<EchoCatalogTrack> outList, HashSet<string> seen, int limit)
    {
        if (outList.Count >= limit) return;
        if (el.ValueKind == JsonValueKind.Object)
        {
            if (el.TryGetProperty("videoRenderer", out var vr) && vr.ValueKind == JsonValueKind.Object)
            {
                var track = ParseVideoRenderer(vr);
                if (track is not null && seen.Add(track.Id))
                {
                    outList.Add(track);
                    if (outList.Count >= limit) return;
                }
            }
            foreach (var prop in el.EnumerateObject())
            {
                ExtractVideoRenderers(prop.Value, outList, seen, limit);
                if (outList.Count >= limit) return;
            }
        }
        else if (el.ValueKind == JsonValueKind.Array)
        {
            foreach (var item in el.EnumerateArray())
            {
                ExtractVideoRenderers(item, outList, seen, limit);
                if (outList.Count >= limit) return;
            }
        }
    }

    private static EchoCatalogTrack? ParseVideoRenderer(JsonElement vr)
    {
        var vid = vr.TryGetProperty("videoId", out var vidEl) ? vidEl.GetString() : null;
        if (string.IsNullOrWhiteSpace(vid) || vid.Length != 11) return null;

        var rawTitle = ReadRunsOrSimple(vr, "title");
        if (string.IsNullOrWhiteSpace(rawTitle)) return null;

        var channel = ReadRunsOrSimple(vr, "ownerText")
            ?? ReadRunsOrSimple(vr, "longBylineText")
            ?? "YouTube";
        channel = Regex.Replace(channel, @"\s*-\s*Topic$", "", RegexOptions.IgnoreCase).Trim();

        var lenText = ReadRunsOrSimple(vr, "lengthText");
        if (string.IsNullOrWhiteSpace(lenText)) return null; // skip livestreams
        var durSec = ParseDurationText(lenText);
        if (durSec is < 45 or > 900) return null; // filter Shorts & multi-hour mixes

        var cleaned = SongTitleCleaner.Clean(rawTitle, channel);
        return new EchoCatalogTrack(
            $"yt-{vid}",
            cleaned.Title,
            cleaned.Artist,
            "YouTube Music",
            "Trending",
            DateTime.UtcNow.Year,
            durSec,
            "YouTube",
            ReadThumbnailUrl(vr) ?? $"https://i.ytimg.com/vi/{vid}/hqdefault.jpg",
            PreviewUrl: null,
            DownloadUrl: null,
            SourceFormat: "mp3",
            EchoTrackAvailability.YouTubeExtractable,
            VideoId: vid,
            PageUrl: $"https://www.youtube.com/watch?v={vid}");
    }

    private static (string Artist, string Title) SplitArtistTitle(string rawTitle, string fallbackChannel)
    {
        var cleaned = SongTitleCleaner.Clean(rawTitle, string.IsNullOrWhiteSpace(fallbackChannel) ? "YouTube Artist" : fallbackChannel);
        return (cleaned.Artist, cleaned.Title);
    }

    private static string? ReadThumbnailUrl(JsonElement obj)
    {
        if (!obj.TryGetProperty("thumbnail", out var thumb) || thumb.ValueKind != JsonValueKind.Object) return null;
        if (!thumb.TryGetProperty("thumbnails", out var thumbs) || thumbs.ValueKind != JsonValueKind.Array) return null;
        string? best = null;
        foreach (var t in thumbs.EnumerateArray())
        {
            if (t.ValueKind == JsonValueKind.Object && t.TryGetProperty("url", out var u) && !string.IsNullOrWhiteSpace(u.GetString()))
                best = u.GetString();
        }
        return best;
    }

    /// <summary>Parses one playlistVideoRenderer (browse VL playlist items).</summary>
    private static EchoCatalogTrack? ParsePlaylistVideoRenderer(JsonElement vr, string album)
    {
        var vid = vr.TryGetProperty("videoId", out var vidEl) ? vidEl.GetString() : null;
        if (string.IsNullOrWhiteSpace(vid) || vid.Length != 11) return null;
        var rawTitle = ReadRunsOrSimple(vr, "title");
        if (string.IsNullOrWhiteSpace(rawTitle)) return null;
        var channel = ReadRunsOrSimple(vr, "shortBylineText")
            ?? ReadRunsOrSimple(vr, "bylineText")
            ?? ReadRunsOrSimple(vr, "longBylineText")
            ?? ReadRunsOrSimple(vr, "ownerText")
            ?? "YouTube";
        var durSec = 0;
        var lenText = ReadRunsOrSimple(vr, "lengthText") ?? ReadRunsOrSimple(vr, "durationText");
        if (!string.IsNullOrWhiteSpace(lenText)) durSec = ParseDurationText(lenText);
        if (durSec == 0 && vr.TryGetProperty("lengthSeconds", out var lsEl))
        {
            if (lsEl.ValueKind == JsonValueKind.Number && lsEl.TryGetInt32(out var ls)) durSec = ls;
            else int.TryParse(lsEl.GetString(), out durSec);
        }
        if (durSec > 3600) return null; // skip multi-hour mixes
        var cleaned = SongTitleCleaner.Clean(rawTitle, channel);
        return new EchoCatalogTrack(
            $"yt-{vid}",
            cleaned.Title,
            cleaned.Artist,
            string.IsNullOrWhiteSpace(album) ? "YouTube Playlist" : album,
            "Playlists",
            DateTime.UtcNow.Year,
            durSec,
            "YouTube",
            ReadThumbnailUrl(vr) ?? $"https://i.ytimg.com/vi/{vid}/mqdefault.jpg",
            PreviewUrl: null,
            DownloadUrl: null,
            SourceFormat: "mp3",
            EchoTrackAvailability.YouTubeExtractable,
            VideoId: vid,
            PageUrl: $"https://www.youtube.com/watch?v={vid}");
    }

    private static void ExtractPlaylistVideoRenderers(JsonElement el, List<EchoCatalogTrack> outList, HashSet<string> seen, int limit, string album)
    {
        if (outList.Count >= limit) return;
        if (el.ValueKind == JsonValueKind.Object)
        {
            if (el.TryGetProperty("playlistVideoRenderer", out var vr) && vr.ValueKind == JsonValueKind.Object)
            {
                var track = ParsePlaylistVideoRenderer(vr, album);
                if (track is not null && seen.Add(track.Id))
                {
                    outList.Add(track);
                    if (outList.Count >= limit) return;
                }
            }
            else if (el.TryGetProperty("videoRenderer", out var vr2) && vr2.ValueKind == JsonValueKind.Object)
            {
                // Browse responses may nest plain videoRenderers.
                var track = ParseVideoRenderer(vr2);
                if (track is null)
                    track = ParsePlaylistVideoRenderer(vr2, album);
                if (track is not null && seen.Add(track.Id))
                {
                    outList.Add(track);
                    if (outList.Count >= limit) return;
                }
            }
            foreach (var prop in el.EnumerateObject())
            {
                ExtractPlaylistVideoRenderers(prop.Value, outList, seen, limit, album);
                if (outList.Count >= limit) return;
            }
        }
        else if (el.ValueKind == JsonValueKind.Array)
        {
            foreach (var item in el.EnumerateArray())
            {
                ExtractPlaylistVideoRenderers(item, outList, seen, limit, album);
                if (outList.Count >= limit) return;
            }
        }
    }

    private static string? ReadRunsOrSimple(JsonElement obj, string propName)
    {
        if (!obj.TryGetProperty(propName, out var prop) || prop.ValueKind != JsonValueKind.Object) return null;
        if (prop.TryGetProperty("simpleText", out var sim)) return sim.GetString();
        if (prop.TryGetProperty("runs", out var runs) && runs.ValueKind == JsonValueKind.Array)
        {
            var sb = new StringBuilder();
            foreach (var r in runs.EnumerateArray())
            {
                if (r.TryGetProperty("text", out var t)) sb.Append(t.GetString());
            }
            return sb.Length > 0 ? sb.ToString() : null;
        }
        return null;
    }

    private static int ParseDurationText(string len)
    {
        var parts = len.Trim().Split(':');
        if (parts.Length == 2 && int.TryParse(parts[0], out var m) && int.TryParse(parts[1], out var s))
            return m * 60 + s;
        if (parts.Length == 3 && int.TryParse(parts[0], out var h) && int.TryParse(parts[1], out var m2) && int.TryParse(parts[2], out var s2))
            return h * 3600 + m2 * 60 + s2;
        return 0;
    }

    private static string? TryExtractYouTubeVideoId(string input)
    {
        if (!input.Contains("youtube.com", StringComparison.OrdinalIgnoreCase) &&
            !input.Contains("youtu.be/", StringComparison.OrdinalIgnoreCase))
            return null;
        var m = Regex.Match(input, @"(?:v=|youtu\.be/|/shorts/)([A-Za-z0-9_-]{11})");
        return m.Success ? m.Groups[1].Value : null;
    }

    private static async Task<(string? Title, string? Author)> FetchYouTubeOEmbedAsync(string vid, HttpClient http, CancellationToken ct)
    {
        try
        {
            using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct);
            linked.CancelAfter(TimeSpan.FromSeconds(6));
            var oembed = $"https://www.youtube.com/oembed?url=https://www.youtube.com/watch?v={Uri.EscapeDataString(vid)}&format=json";
            using var resp = await http.GetAsync(oembed, linked.Token);
            if (!resp.IsSuccessStatusCode) return (null, null);
            using var s = await resp.Content.ReadAsStreamAsync(linked.Token);
            using var doc = await JsonDocument.ParseAsync(s, cancellationToken: linked.Token);
            var t = doc.RootElement.TryGetProperty("title", out var tEl) ? tEl.GetString() : null;
            var a = doc.RootElement.TryGetProperty("author_name", out var aEl) ? aEl.GetString() : null;
            return (t, a);
        }
        catch { return (null, null); }
    }

    // ---------- Playlist search / expansion / templates (Android parity) ----------
    // Android resolves YouTube via a temporary Invidious instance
    // (youtube_invidious_provider.dart, "remove before store"). Windows uses
    // the native InnerTube API plus an optional yt-dlp flat-playlist
    // fallback — same user-facing features, platform-native transport.

    internal sealed record PlaylistSummary(string Id, string Title, string Author, int VideoCount, string? Thumbnail);

    internal static readonly IReadOnlyDictionary<string, string> PlaylistCategories = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase)
    {
        ["Afrobeats"] = "Afrobeats playlist",
        ["Hip-Hop"] = "Hip hop hits playlist",
        ["Pop"] = "Pop hits playlist",
        ["R&B"] = "R&B hits playlist",
        ["Gospel"] = "Gospel worship playlist",
        ["Amapiano"] = "Amapiano playlist",
        ["Country"] = "Country hits playlist",
        ["Rock"] = "Rock hits playlist",
        ["Latin"] = "Latin hits playlist",
        ["Dancehall"] = "Dancehall playlist",
        ["Electronic"] = "Electronic dance music playlist",
        ["Classical"] = "Classical music playlist",
    };

    internal static readonly IReadOnlyDictionary<string, string> PlaylistTemplates = new Dictionary<string, string>
    {
        ["best_of"] = "Best of Artistes",
        ["top_year"] = "Top Songs of Year",
        ["awards"] = "Award Winning",
        ["trending"] = "Trending Now",
        ["new_releases"] = "New Releases",
        ["essentials"] = "Timeless Hits",
    };

    private static string AndroidRegionKey(string? region) => (region ?? "").ToUpperInvariant() switch
    {
        "NG" or "NIGERIA" => "Nigeria",
        "US" => "US",
        "GB" or "UK" => "UK",
        _ => "Global",
    };

    private static readonly IReadOnlyDictionary<string, string> RegionLabels = new Dictionary<string, string>
    {
        ["Nigeria"] = "Nigeria",
        ["US"] = "United States",
        ["UK"] = "United Kingdom",
        ["Global"] = "World",
    };

    private static readonly IReadOnlyDictionary<string, string> RegionContinents = new Dictionary<string, string>
    {
        ["Nigeria"] = "Africa",
        ["US"] = "North America",
        ["UK"] = "Europe",
        ["Global"] = "World",
    };

    private static readonly IReadOnlyDictionary<string, IReadOnlyList<string>> RegionArtistes = new Dictionary<string, IReadOnlyList<string>>
    {
        ["Nigeria"] = ["Burna Boy", "Wizkid", "Davido", "Rema", "Asake", "Ayra Starr", "Tems", "Fireboy DML", "Olamide", "Seyi Vibez", "Omah Lay", "Adekunle Gold", "Tiwa Savage", "Kizz Daniel"],
        ["US"] = ["Taylor Swift", "Drake", "Kendrick Lamar", "The Weeknd", "Billie Eilish", "Ariana Grande", "Bruno Mars", "Beyoncé", "Rihanna", "Post Malone", "SZA", "Morgan Wallen", "Sabrina Carpenter", "Travis Scott"],
        ["UK"] = ["Adele", "Ed Sheeran", "Central Cee", "Dua Lipa", "Coldplay", "Stormzy", "Harry Styles", "Sam Smith", "Dave", "Little Simz", "Lewis Capaldi", "Charli XCX", "PinkPantheress", "Arlo Parks"],
        ["Global"] = ["Burna Boy", "Wizkid", "Davido", "Rema", "Tems", "Taylor Swift", "Drake", "The Weeknd", "Billie Eilish", "Bad Bunny", "Rihanna", "Bruno Mars", "Kendrick Lamar", "SZA"],
    };

    private static readonly IReadOnlyList<string> TopYearGenres = ["Afrobeats", "Amapiano", "Gospel", "Hip-Hop", "Pop", "R&B", "Country", "Rock", "Latin", "Dancehall", "Electronic", "Classical", "Jazz", "Ambient", "Highlife", "Reggae"];

    internal static IReadOnlyList<string> HomeCategoriesFor(string? region) => AndroidRegionKey(region) switch
    {
        "Nigeria" => ["Afrobeats", "Amapiano", "Gospel", "Hip-Hop", "Dancehall"],
        "US" => ["Hip-Hop", "Pop", "Country", "R&B", "Rock"],
        "UK" => ["Pop", "Hip-Hop", "Electronic", "Rock", "R&B"],
        _ => ["Afrobeats", "Hip-Hop", "Pop", "R&B", "Latin"],
    };

    internal static List<string> AwardQueries(string? region, int? year = null)
    {
        var y = year ?? DateTime.Now.Year;
        var prev = y - 1;
        var key = AndroidRegionKey(region);
        var continent = RegionContinents.TryGetValue(key, out var c) ? c : "World";
        return key switch
        {
            "Nigeria" =>
            [
                $"Headies award winning songs {y} playlist",
                $"Award winning Afrobeats songs in Nigeria in {y} playlist",
                $"Grammy winning African songs {y} playlist",
                $"AFRIMMA award winning songs {y} playlist",
                $"Award winning gospel songs in Nigeria in {y} playlist",
                $"Award winning songs in Africa in {prev} playlist",
            ],
            "US" =>
            [
                $"Grammy winning songs {y} playlist",
                $"Billboard award winning songs {y} playlist",
                $"BET award winning songs {y} playlist",
                $"Award winning pop songs in United States in {y} playlist",
                $"Award winning hip hop songs in United States in {y} playlist",
                $"American Music Award winning songs {prev} playlist",
            ],
            "UK" =>
            [
                $"BRIT award winning songs {y} playlist",
                $"Mercury Prize winning songs {prev} playlist",
                $"MOBO award winning songs {y} playlist",
                $"Award winning songs in United Kingdom in {y} playlist",
                $"Award winning pop songs in Europe in {y} playlist",
                $"Grammy winning UK songs {y} playlist",
            ],
            _ =>
            [
                $"Grammy winning songs {y} playlist",
                $"Billboard award winning songs {y} playlist",
                $"BET award winning songs {y} playlist",
                $"Award winning songs in {continent} in {y} playlist",
                $"MTV VMA winning songs {y} playlist",
                $"Award winning songs in World in {prev} playlist",
            ],
        };
    }

    private static async Task<string?> PostInnerTubeJsonAsync(string path, object payload, HttpClient http, CancellationToken ct, int timeoutSeconds = 15)
    {
        try
        {
            using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct);
            linked.CancelAfter(TimeSpan.FromSeconds(timeoutSeconds));
            var json = JsonSerializer.Serialize(payload);
            using var req = new HttpRequestMessage(HttpMethod.Post, path)
            {
                Content = new StringContent(json, Encoding.UTF8, "application/json"),
            };
            req.Headers.UserAgent.Clear();
            req.Headers.UserAgent.ParseAdd("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36");
            using var resp = await http.SendAsync(req, linked.Token);
            if (!resp.IsSuccessStatusCode) return null;
            return await resp.Content.ReadAsStringAsync(linked.Token);
        }
        catch { return null; }
    }

    private static object InnerTubeContext(string glCode) => new
    {
        client = new
        {
            clientName = "WEB",
            clientVersion = "2.20250101.00.00",
            hl = "en",
            gl = glCode,
        }
    };

    internal static async Task<List<PlaylistSummary>> SearchYouTubePlaylistsAsync(string query, string glCode, int limit, HttpClient http, CancellationToken ct)
    {
        var summaries = new List<PlaylistSummary>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var body = await PostInnerTubeJsonAsync(
            "https://www.youtube.com/youtubei/v1/search?prettyPrint=false",
            new { context = InnerTubeContext(glCode), query },
            http, ct);
        if (string.IsNullOrEmpty(body)) return summaries;
        try
        {
            using var doc = JsonDocument.Parse(body);
            ExtractPlaylistRenderers(doc.RootElement, summaries, seen, limit);
        }
        catch { }
        return summaries;
    }

    private static void ExtractPlaylistRenderers(JsonElement el, List<PlaylistSummary> outList, HashSet<string> seen, int limit)
    {
        if (outList.Count >= limit) return;
        if (el.ValueKind == JsonValueKind.Object)
        {
            if (el.TryGetProperty("playlistRenderer", out var pr) && pr.ValueKind == JsonValueKind.Object)
            {
                var summary = ParsePlaylistRenderer(pr);
                if (summary is not null && seen.Add(summary.Id))
                {
                    outList.Add(summary);
                    if (outList.Count >= limit) return;
                }
            }
            foreach (var prop in el.EnumerateObject())
            {
                ExtractPlaylistRenderers(prop.Value, outList, seen, limit);
                if (outList.Count >= limit) return;
            }
        }
        else if (el.ValueKind == JsonValueKind.Array)
        {
            foreach (var item in el.EnumerateArray())
            {
                ExtractPlaylistRenderers(item, outList, seen, limit);
                if (outList.Count >= limit) return;
            }
        }
    }

    private static PlaylistSummary? ParsePlaylistRenderer(JsonElement pr)
    {
        var id = pr.TryGetProperty("playlistId", out var idEl) ? idEl.GetString() : null;
        if (string.IsNullOrWhiteSpace(id)) return null;
        var title = ReadRunsOrSimple(pr, "title");
        if (string.IsNullOrWhiteSpace(title)) return null;
        var author = ReadRunsOrSimple(pr, "ownerText") ?? ReadRunsOrSimple(pr, "shortBylineText") ?? ReadRunsOrSimple(pr, "longBylineText") ?? "";
        var countText = ReadRunsOrSimple(pr, "videoCountText") ?? "";
        var videoCount = 0;
        var m = Regex.Match(countText, @"([\d,]+)");
        if (m.Success) int.TryParse(m.Groups[1].Value.Replace(",", ""), out videoCount);
        return new PlaylistSummary(id, title.Trim(), author.Trim(), videoCount, ReadThumbnailUrl(pr));
    }

    internal static async Task<EchoCuratedPlaylist?> ExpandPlaylistAsync(PlaylistSummary summary, string region, HttpClient http, CancellationToken ct, int maxTracks = 60, string category = "Playlists")
    {
        var tracks = new List<EchoCatalogTrack>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var body = await PostInnerTubeJsonAsync(
            "https://www.youtube.com/youtubei/v1/browse?prettyPrint=false",
            new { context = InnerTubeContext(NormalizeGl(region)), browseId = "VL" + summary.Id },
            http, ct, timeoutSeconds: 20);
        if (!string.IsNullOrEmpty(body))
        {
            try
            {
                using var doc = JsonDocument.Parse(body);
                ExtractPlaylistVideoRenderers(doc.RootElement, tracks, seen, maxTracks, summary.Title);
            }
            catch { }
        }
        if (tracks.Count == 0)
            tracks = await YtDlpFlatPlaylistAsync(summary.Id, summary.Title, ct);
        if (tracks.Count == 0) return null;
        if (tracks.Count > maxTracks) tracks = tracks.Take(maxTracks).ToList();
        return new EchoCuratedPlaylist(
            $"yt-pl-{summary.Id}",
            summary.Title,
            string.IsNullOrWhiteSpace(summary.Author) ? $"{tracks.Count} tracks" : $"{summary.Author} · {tracks.Count} tracks",
            category,
            region,
            "YouTube",
            summary.Thumbnail ?? tracks[0].CoverArtUrl,
            SupportsFullMp3: true,
            tracks);
    }

    private static async Task<List<EchoCatalogTrack>> YtDlpFlatPlaylistAsync(string playlistId, string album, CancellationToken ct)
    {
        var tracks = new List<EchoCatalogTrack>();
        var ytDlp = MediaEngineLocator.FindYtDlpPath();
        if (string.IsNullOrEmpty(ytDlp)) return tracks;
        try
        {
            var psi = new ProcessStartInfo(ytDlp)
            {
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
            };
            psi.ArgumentList.Add("--flat-playlist");
            psi.ArgumentList.Add("-J");
            psi.ArgumentList.Add("--no-warnings");
            psi.ArgumentList.Add($"https://www.youtube.com/playlist?list={Uri.EscapeDataString(playlistId)}");
            using var proc = Process.Start(psi);
            if (proc is null) return tracks;
            using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct);
            linked.CancelAfter(TimeSpan.FromSeconds(45));
            var outTask = proc.StandardOutput.ReadToEndAsync(linked.Token);
            await proc.WaitForExitAsync(linked.Token);
            if (proc.ExitCode != 0) return tracks;
            using var doc = JsonDocument.Parse(await outTask);
            if (!doc.RootElement.TryGetProperty("entries", out var entries) || entries.ValueKind != JsonValueKind.Array) return tracks;
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (var e in entries.EnumerateArray())
            {
                if (e.ValueKind != JsonValueKind.Object) continue;
                var vid = e.TryGetProperty("id", out var idEl) ? idEl.GetString() : null;
                var title = e.TryGetProperty("title", out var tEl) ? tEl.GetString() : null;
                if (string.IsNullOrWhiteSpace(vid) || vid.Length != 11 || string.IsNullOrWhiteSpace(title)) continue;
                if (!seen.Add(vid)) continue;
                var author = e.TryGetProperty("uploader", out var uEl) ? uEl.GetString()
                    : e.TryGetProperty("channel", out var cEl) ? cEl.GetString() : "YouTube";
                var dur = e.TryGetProperty("duration", out var dEl) && dEl.TryGetInt32(out var dv) ? dv : 0;
                if (dur > 3600) continue;
                string? thumb = null;
                if (e.TryGetProperty("thumbnails", out var thArr) && thArr.ValueKind == JsonValueKind.Array && thArr.GetArrayLength() > 0)
                {
                    var last = thArr[thArr.GetArrayLength() - 1];
                    if (last.ValueKind == JsonValueKind.Object && last.TryGetProperty("url", out var tu)) thumb = tu.GetString();
                }
                var cleaned = SongTitleCleaner.Clean(title, author ?? "YouTube");
                tracks.Add(new EchoCatalogTrack(
                    $"yt-{vid}", cleaned.Title, cleaned.Artist, album, "Playlists", DateTime.UtcNow.Year, dur, "YouTube",
                    thumb ?? $"https://i.ytimg.com/vi/{vid}/mqdefault.jpg",
                    PreviewUrl: null, DownloadUrl: null, SourceFormat: "mp3",
                    EchoTrackAvailability.YouTubeExtractable, VideoId: vid,
                    PageUrl: $"https://www.youtube.com/watch?v={vid}"));
            }
        }
        catch { }
        return tracks;
    }

    internal static async Task<List<EchoCuratedPlaylist>> FetchPlaylistCategoryAsync(string label, string region, HttpClient http, CancellationToken ct, int maxPlaylists = 2, int maxTracks = 60)
    {
        var outList = new List<EchoCuratedPlaylist>();
        var query = PlaylistCategories.TryGetValue(label, out var q) ? q : $"{label} playlist";
        var summaries = await SearchYouTubePlaylistsAsync(query, NormalizeGl(region), Math.Max(4, maxPlaylists * 2), http, ct);
        summaries = summaries.Where(s => s.VideoCount == 0 || s.VideoCount >= 5).Take(maxPlaylists).ToList();
        using var throttle = new SemaphoreSlim(3);
        var tasks = summaries.Select(async s =>
        {
            await throttle.WaitAsync(ct);
            try { return await ExpandPlaylistAsync(s, region, http, ct, maxTracks); }
            catch { return null; }
            finally { throttle.Release(); }
        });
        var expanded = await Task.WhenAll(tasks);
        outList.AddRange(expanded.Where(p => p is not null).Cast<EchoCuratedPlaylist>());
        return outList;
    }

    /// <summary>Genre/category tracks: YouTube video search merged with the
    /// top matching playlist's videos (deduplicated by video id).</summary>
    internal static async Task<List<EchoCatalogTrack>> FetchGenreTracksAsync(string label, HttpClient http, CancellationToken ct, int maxTracks = 30)
    {
        var outList = new List<EchoCatalogTrack>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        void AddAll(IEnumerable<EchoCatalogTrack> items)
        {
            foreach (var t in items)
            {
                if (outList.Count >= maxTracks) return;
                if (seen.Add(t.Id)) outList.Add(t);
            }
        }
        AddAll(await SearchYouTubeInnerTubeAsync($"{label} official music video", NormalizeGl("Global"), maxTracks, http, ct));
        try
        {
            var playlists = await FetchPlaylistCategoryAsync(label, "Genre", http, ct, maxPlaylists: 2, maxTracks: 25);
            foreach (var pl in playlists)
            {
                AddAll(pl.Tracks);
                if (outList.Count >= maxTracks) break;
            }
        }
        catch { }
        return outList;
    }

    private static async Task<EchoCuratedPlaylist?> TopPlaylistForQueryAsync(string query, string region, HttpClient http, CancellationToken ct, int maxTracks = 60)
    {
        var summaries = await SearchYouTubePlaylistsAsync(query, NormalizeGl(region), 6, http, ct);
        foreach (var s in summaries.Where(x => x.VideoCount == 0 || x.VideoCount >= 5))
        {
            var expanded = await ExpandPlaylistAsync(s, region, http, ct, maxTracks);
            if (expanded is not null && expanded.Tracks.Count > 0) return expanded;
        }
        return null;
    }

    /// <summary>Resolves a playlist template ("Best of &lt;artiste&gt;",
    /// "Top &lt;genre&gt; songs of &lt;year&gt;", "Award winning…") into real
    /// expanded playlists of individual tracks.</summary>
    internal static async Task<List<EchoCuratedPlaylist>> FetchTemplateAsync(string template, string region, HttpClient http, CancellationToken ct)
    {
        var now = DateTime.Now;
        var year = now.Year;
        var month = now.ToString("MMMM", System.Globalization.CultureInfo.InvariantCulture);
        var androidKey = AndroidRegionKey(region);
        var label = RegionLabels.TryGetValue(androidKey, out var l) ? l : "World";
        var queries = template switch
        {
            "best_of" => (RegionArtistes.TryGetValue(androidKey, out var artistes) ? artistes : RegionArtistes["Global"])
                .Take(8).Select(a => $"Best of {a} playlist {year}").ToList(),
            "top_year" => TopYearGenres.Take(8).Select(g => $"Top {g} songs of {year} playlist").ToList(),
            "awards" => AwardQueries(region, year),
            "trending" =>
            [
                $"Trending songs {label} {month} {year} playlist",
                $"Top hits {month} {year} playlist",
                $"Viral songs {year} playlist",
                "Trending Afrobeats songs 2026 playlist".Replace("2026", year.ToString()),
                $"Trending pop songs {year} playlist",
                $"Trending hip hop songs {year} playlist",
            ],
            "new_releases" =>
            [
                $"New songs {month} {year} playlist",
                $"New music {year} playlist",
                $"New Afrobeats songs {year} playlist",
                $"New pop songs {year} playlist",
                $"New R&B songs {year} playlist",
                $"New hip hop songs {year} playlist",
            ],
            "essentials" =>
            [
                "Classic hits playlist",
                "Throwback hits playlist",
                "90s 2000s hits playlist",
                "Best love songs playlist",
                "Party hits playlist",
                "Road trip songs playlist",
            ],
            _ => [$"{template} playlist {year}"],
        };
        using var throttle = new SemaphoreSlim(3);
        var tasks = queries.Select(async q =>
        {
            await throttle.WaitAsync(ct);
            try { return await TopPlaylistForQueryAsync(q, region, http, ct); }
            catch { return null; }
            finally { throttle.Release(); }
        });
        var results = await Task.WhenAll(tasks);
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var outList = new List<EchoCuratedPlaylist>();
        foreach (var pl in results.Where(p => p is not null).Cast<EchoCuratedPlaylist>())
        {
            if (seen.Add(pl.Id)) outList.Add(pl);
        }
        return outList;
    }

    /// <summary>Region playlist section for the Discover home: one real
    /// YouTube playlist per category, expanded into individual tracks.</summary>
    internal static async Task<List<EchoCuratedPlaylist>> FetchCatalogPlaylistsAsync(string region, HttpClient http, CancellationToken ct)
    {
        // Parallel per-category expansion (Android Future.wait parity);
        // sequential expansion made first-load Discover exceed 75 s.
        var categories = HomeCategoriesFor(region);
        using var throttle = new SemaphoreSlim(3);
        var tasks = categories.Select(async category =>
        {
            await throttle.WaitAsync(ct);
            try { return await FetchPlaylistCategoryAsync(category, region, http, ct, maxPlaylists: 1, maxTracks: 30); }
            catch { return new List<EchoCuratedPlaylist>(); }
            finally { throttle.Release(); }
        });
        var results = await Task.WhenAll(tasks);
        var outList = new List<EchoCuratedPlaylist>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var lists in results)
        {
            foreach (var pl in lists)
            {
                if (seen.Add(pl.Id)) outList.Add(pl);
            }
        }
        return outList;
    }
}

internal sealed class InternetArchiveAudioProvider : IEchoCatalogProvider
{
    public string SourceId => "archive-org";
    public string DisplayName => "Internet Archive CC";
    public bool SupportsFullMp3 => true;

    public async Task<IReadOnlyList<EchoCuratedPlaylist>> FetchAsync(string region, HttpClient http, CancellationToken ct)
    {
        try
        {
            using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct);
            linked.CancelAfter(TimeSpan.FromSeconds(20));
            const string searchUrl = "https://archive.org/advancedsearch.php?q=mediatype:audio+AND+collection:(netlabels+OR+audio_music)&fl[]=identifier,title,creator&rows=20&page=1&output=json";
            using var resp = await http.GetAsync(searchUrl, linked.Token);
            if (!resp.IsSuccessStatusCode) return [];
            using var stream = await resp.Content.ReadAsStreamAsync(linked.Token);
            using var doc = await JsonDocument.ParseAsync(stream, cancellationToken: linked.Token);
            if (!doc.RootElement.TryGetProperty("response", out var rNode) ||
                !rNode.TryGetProperty("docs", out var docs) ||
                docs.ValueKind != JsonValueKind.Array)
                return [];

            var candidates = new List<(string Id, string Title, string Creator)>();
            foreach (var item in docs.EnumerateArray())
            {
                var identifier = item.TryGetProperty("identifier", out var idEl) ? idEl.GetString() : null;
                var title = item.TryGetProperty("title", out var tEl) ? tEl.GetString() : null;
                var creator = item.TryGetProperty("creator", out var cEl)
                    ? (cEl.ValueKind == JsonValueKind.Array && cEl.GetArrayLength() > 0 ? cEl[0].GetString() : cEl.GetString())
                    : "Netlabel Artist";
                if (!string.IsNullOrWhiteSpace(identifier) && !string.IsNullOrWhiteSpace(title))
                    candidates.Add((identifier, title, creator ?? "Netlabel Artist"));
            }

            // Android parity (8eb353c): metadata lives at
            // https://archive.org/metadata/{identifier} with a top-level
            // files[] array — the old /files suffix returned empty results.
            // Attempts cap 12, keep up to 6 tracks (largest MP3 preferred,
            // else largest FLAC/OGG for transcoding by the download manager).
            var metaTasks = candidates.Take(12).Select(async c =>
            {
                try
                {
                    var track = await TrackForIdentifierAsync(c.Id, c.Title, c.Creator, http, linked.Token);
                    return track;
                }
                catch { return null; }
            });

            var fetched = await Task.WhenAll(metaTasks);
            var tracks = fetched.Where(t => t is not null).Cast<EchoCatalogTrack>().Take(6).ToList();
            if (tracks.Count == 0) return [];
            return
            [
                new EchoCuratedPlaylist(
                    "ia-cc-netlabels",
                    "Creative Commons Netlabel Picks",
                    "Open-licensed full MP3 releases from Internet Archive",
                    "Free MP3 (CC)",
                    region,
                    DisplayName,
                    tracks[0].CoverArtUrl,
                    SupportsFullMp3: true,
                    tracks),
            ];
        }
        catch { return []; }
    }

    /// <summary>Full-length CC/netlabel tracks matching a free-text term
    /// (genre sections), each with a direct archive.org download URL.</summary>
    internal static async Task<List<EchoCatalogTrack>> FetchByTermAsync(string term, HttpClient http, CancellationToken ct)
    {
        if (string.IsNullOrWhiteSpace(term)) return [];
        var query = $"mediatype:audio+AND+{Uri.EscapeDataString(term.Trim())}";
        return await CollectTracksAsync(query, 10, http, ct);
    }

    private static async Task<List<EchoCatalogTrack>> CollectTracksAsync(string query, int maxTracks, HttpClient http, CancellationToken ct)
    {
        try
        {
            using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct);
            linked.CancelAfter(TimeSpan.FromSeconds(30));
            var searchUrl = $"https://archive.org/advancedsearch.php?q={query}&fl[]=identifier,title,creator&rows=20&page=1&output=json";
            using var resp = await http.GetAsync(searchUrl, linked.Token);
            if (!resp.IsSuccessStatusCode) return [];
            using var stream = await resp.Content.ReadAsStreamAsync(linked.Token);
            using var doc = await JsonDocument.ParseAsync(stream, cancellationToken: linked.Token);
            var docs = ParseSearchDocs(doc.RootElement);
            var tracks = new List<EchoCatalogTrack>();
            var attempts = 0;
            foreach (var d in docs)
            {
                if (tracks.Count >= maxTracks || attempts >= 12) break;
                attempts++;
                var track = await TrackForIdentifierAsync(d.Identifier, d.Title, d.Creator, http, linked.Token);
                if (track is not null) tracks.Add(track);
            }
            return tracks;
        }
        catch { return []; }
    }

    private static async Task<EchoCatalogTrack?> TrackForIdentifierAsync(string identifier, string title, string creator, HttpClient http, CancellationToken ct)
    {
        var metaUrl = $"https://archive.org/metadata/{Uri.EscapeDataString(identifier)}";
        using var metaResp = await http.GetAsync(metaUrl, ct);
        if (!metaResp.IsSuccessStatusCode) return null;
        using var metaStream = await metaResp.Content.ReadAsStreamAsync(ct);
        using var metaDoc = await JsonDocument.ParseAsync(metaStream, cancellationToken: ct);
        var picked = PickAudioFile(metaDoc.RootElement);
        if (picked is null) return null;
        var (fileName, format, _) = picked.Value;
        var dlUrl = $"https://archive.org/download/{Uri.EscapeDataString(identifier)}/{Uri.EscapeDataString(fileName)}";
        var isMp3 = string.Equals(format, "mp3", StringComparison.OrdinalIgnoreCase);
        return new EchoCatalogTrack(
            $"ia-{identifier}",
            title,
            creator,
            "Internet Archive Netlabels",
            "Creative Commons",
            0,
            0,
            "Internet Archive",
            $"https://archive.org/services/img/{Uri.EscapeDataString(identifier)}",
            dlUrl,
            dlUrl,
            format,
            isMp3 ? EchoTrackAvailability.FreeMp3Download : EchoTrackAvailability.TranscodeToMp3);
    }

    internal static List<(string Identifier, string Title, string Creator)> ParseSearchDocs(JsonElement root)
    {
        var docs = new List<(string Identifier, string Title, string Creator)>();
        if (root.ValueKind != JsonValueKind.Object) return docs;
        if (!root.TryGetProperty("response", out var rNode) || rNode.ValueKind != JsonValueKind.Object) return docs;
        if (!rNode.TryGetProperty("docs", out var arr) || arr.ValueKind != JsonValueKind.Array) return docs;
        foreach (var item in arr.EnumerateArray())
        {
            var identifier = item.TryGetProperty("identifier", out var idEl) ? idEl.GetString() : null;
            if (string.IsNullOrWhiteSpace(identifier)) continue;
            var title = item.TryGetProperty("title", out var tEl) ? tEl.GetString() : null;
            var creator = item.TryGetProperty("creator", out var cEl)
                ? (cEl.ValueKind == JsonValueKind.Array && cEl.GetArrayLength() > 0 ? cEl[0].GetString() : cEl.GetString())
                : null;
            docs.Add((identifier, string.IsNullOrWhiteSpace(title) ? "Unknown title" : title, string.IsNullOrWhiteSpace(creator) ? "Unknown Artist" : creator!));
        }
        return docs;
    }

    /// <summary>Picks the best audio file from an IA metadata payload:
    /// largest MP3, else largest FLAC/OGG (transcode), else null.</summary>
    internal static (string FileName, string Format, long Size)? PickAudioFile(JsonElement root)
    {
        if (root.ValueKind != JsonValueKind.Object) return null;
        if (!root.TryGetProperty("files", out var files) || files.ValueKind != JsonValueKind.Array) return null;
        (string FileName, string Format, long Size)? best = null;
        var bestScore = -1L;
        foreach (var f in files.EnumerateArray())
        {
            if (f.ValueKind != JsonValueKind.Object) continue;
            var name = f.TryGetProperty("name", out var nEl) ? nEl.GetString() : null;
            if (string.IsNullOrWhiteSpace(name)) continue;
            var lower = name.ToLowerInvariant();
            string? format = null;
            var score = 0;
            if (lower.EndsWith(".mp3", StringComparison.Ordinal)) { format = "mp3"; score = 2; }
            else if (lower.EndsWith(".flac", StringComparison.Ordinal)) { format = "flac"; score = 1; }
            else if (lower.EndsWith(".ogg", StringComparison.Ordinal)) { format = "ogg"; score = 1; }
            if (format is null) continue;
            var size = 0L;
            if (f.TryGetProperty("size", out var sEl))
            {
                if (sEl.ValueKind == JsonValueKind.Number && sEl.TryGetInt64(out var n)) size = n;
                else long.TryParse(sEl.GetString(), out size);
            }
            var rank = score * 1_000_000_000L + size;
            if (rank > bestScore)
            {
                bestScore = rank;
                best = (name, format, size);
            }
        }
        return best;
    }
}

internal sealed class CustomAndSelfHostedProvider : IEchoCatalogProvider
{
    private readonly EchoSelfHostedSourceConfig? _config;

    public CustomAndSelfHostedProvider(EchoSelfHostedSourceConfig? config) => _config = config;

    public string SourceId => "self-hosted";
    public string DisplayName => _config?.Kind switch
    {
        "Jellyfin" => "Jellyfin Personal Server",
        "CustomJson" => "Custom Catalog Feed",
        _ => "OpenSubsonic / Navidrome",
    };
    public bool SupportsFullMp3 => true;

    public async Task<IReadOnlyList<EchoCuratedPlaylist>> FetchAsync(string region, HttpClient http, CancellationToken ct)
    {
        if (_config is null) return [];
        var list = new List<EchoCuratedPlaylist>();

        if (!string.IsNullOrWhiteSpace(_config.CustomCatalogJsonUrl) &&
            Uri.TryCreate(_config.CustomCatalogJsonUrl.Trim(), UriKind.Absolute, out var customUri) &&
            customUri.Scheme is "http" or "https")
        {
            list.AddRange(await FetchCustomJsonCatalogAsync(customUri, region, http, ct));
        }

        if (!string.IsNullOrWhiteSpace(_config.ServerUrl) &&
            Uri.TryCreate(_config.ServerUrl.TrimEnd('/'), UriKind.Absolute, out var serverUri) &&
            serverUri.Scheme is "http" or "https" &&
            !string.IsNullOrWhiteSpace(_config.Username))
        {
            if (string.Equals(_config.Kind, "Jellyfin", StringComparison.OrdinalIgnoreCase))
                list.AddRange(await FetchJellyfinPlaylistsAsync(serverUri, _config, region, http, ct));
            else
                list.AddRange(await FetchOpenSubsonicPlaylistsAsync(serverUri, _config, region, http, ct));
        }

        return list;
    }

    private async Task<List<EchoCuratedPlaylist>> FetchCustomJsonCatalogAsync(Uri uri, string region, HttpClient http, CancellationToken ct)
    {
        var list = new List<EchoCuratedPlaylist>();
        try
        {
            using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct);
            linked.CancelAfter(TimeSpan.FromSeconds(7));
            using var resp = await http.GetAsync(uri, linked.Token);
            if (!resp.IsSuccessStatusCode) return list;
            using var stream = await resp.Content.ReadAsStreamAsync(linked.Token);
            using var doc = await JsonDocument.ParseAsync(stream, cancellationToken: linked.Token);
            var root = doc.RootElement;
            // Android parseCustomJson parity: tolerant shapes — a bare
            // track list, {tracks:[…]}, or the Windows {playlists:[…]} shape.
            if (root.ValueKind == JsonValueKind.Array)
            {
                var bareTracks = ParseCustomTrackList(root, "", "", null);
                if (bareTracks.Count > 0)
                {
                    list.Add(new EchoCuratedPlaylist(
                        $"custom-json-{region}",
                        "Custom Playlist",
                        "Your JSON source",
                        "Custom",
                        region,
                        "Self-Hosted",
                        bareTracks[0].CoverArtUrl,
                        SupportsFullMp3: true,
                        bareTracks));
                    return list;
                }
                // Fall through: array of playlist objects.
            }
            else if (root.ValueKind == JsonValueKind.Object &&
                     root.TryGetProperty("tracks", out var rootTracks) && rootTracks.ValueKind == JsonValueKind.Array &&
                     !(root.TryGetProperty("playlists", out var pCheck) && pCheck.ValueKind == JsonValueKind.Array))
            {
                var tracks = ParseCustomTrackList(rootTracks, GetStr(root, "title") ?? "Custom Playlist", GetStr(root, "genre") ?? "", GetStr(root, "coverArtUrl"));
                if (tracks.Count > 0)
                {
                    list.Add(new EchoCuratedPlaylist(
                        GetStr(root, "id") ?? $"custom-json-{region}",
                        GetStr(root, "title") ?? "Custom Playlist",
                        GetStr(root, "subtitle") ?? "Your JSON source",
                        GetStr(root, "category") ?? "Custom",
                        GetStr(root, "region") ?? region,
                        "Self-Hosted",
                        GetStr(root, "coverArtUrl") ?? tracks[0].CoverArtUrl,
                        SupportsFullMp3: true,
                        tracks));
                }
                return list;
            }
            JsonElement playlistsArr;
            if (root.ValueKind == JsonValueKind.Array)
                playlistsArr = root;
            else if (root.TryGetProperty("playlists", out var pEl) && pEl.ValueKind == JsonValueKind.Array)
                playlistsArr = pEl;
            else
                return list;

            foreach (var pl in playlistsArr.EnumerateArray())
            {
                var id = GetStr(pl, "id") ?? Guid.NewGuid().ToString("N");
                var title = GetStr(pl, "title") ?? "Custom Playlist";
                var subtitle = GetStr(pl, "subtitle") ?? "Self-Hosted / Custom MP3 Feed";
                var category = GetStr(pl, "category") ?? "Self-Hosted";
                var plRegion = GetStr(pl, "region") ?? region;
                var cover = GetStr(pl, "coverArtUrl");
                var tracks = new List<EchoCatalogTrack>();

                if (pl.TryGetProperty("tracks", out var tArr) && tArr.ValueKind == JsonValueKind.Array)
                {
                    tracks.AddRange(ParseCustomTrackList(tArr, title, "", cover));
                }
                list.Add(new EchoCuratedPlaylist(id, title, subtitle, category, plRegion, "Self-Hosted", cover, tracks.Any(t => t.CanDownloadMp3), tracks));
            }
        }
        catch { }
        return list;
    }

    /// <summary>Tolerant custom-JSON track parser (Android parseCustomJson):
    /// url|audioUrl|downloadUrl|streamUrl, artwork|artworkUrl|coverArtUrl,
    /// preview|previewUrl, duration|durationSeconds.</summary>
    internal static List<EchoCatalogTrack> ParseCustomTrackList(JsonElement arr, string albumFallback, string genreFallback, string? coverFallback)
    {
        var tracks = new List<EchoCatalogTrack>();
        if (arr.ValueKind != JsonValueKind.Array) return tracks;
        foreach (var tr in arr.EnumerateArray())
        {
            var track = ParseCustomTrack(tr, albumFallback, genreFallback, coverFallback, tracks.Count);
            if (track is not null) tracks.Add(track);
        }
        return tracks;
    }

    internal static EchoCatalogTrack? ParseCustomTrack(JsonElement tr, string albumFallback, string genreFallback, string? coverFallback, int index = 0)
    {
        if (tr.ValueKind != JsonValueKind.Object) return null;
        var title = GetStr(tr, "title");
        if (string.IsNullOrWhiteSpace(title)) return null;
        var artist = GetStr(tr, "artist") ?? "Unknown Artist";
        var url = GetStr(tr, "url") ?? GetStr(tr, "audioUrl") ?? GetStr(tr, "downloadUrl") ?? GetStr(tr, "streamUrl");
        var preview = GetStr(tr, "preview") ?? GetStr(tr, "previewUrl");
        var cover = GetStr(tr, "artwork") ?? GetStr(tr, "artworkUrl") ?? GetStr(tr, "coverArtUrl") ?? coverFallback;
        var isMp3 = url is not null && url.EndsWith(".mp3", StringComparison.OrdinalIgnoreCase);
        var format = GetStr(tr, "sourceFormat") ?? (url is null ? null : isMp3 ? "mp3" : url.Contains(".flac", StringComparison.OrdinalIgnoreCase) ? "flac" : "mp3");
        var duration = GetInt(tr, "duration") ?? GetInt(tr, "durationSeconds") ?? 0;
        var track = new EchoCatalogTrack(
            GetStr(tr, "id") is { } rawId ? $"custom-{rawId}" : $"custom-{index}",
            title,
            artist,
            GetStr(tr, "album") ?? albumFallback,
            GetStr(tr, "genre") ?? genreFallback,
            GetInt(tr, "year") ?? 0,
            duration,
            "Self-Hosted",
            cover,
            preview,
            url,
            format,
            url is not null
                ? (isMp3 ? EchoTrackAvailability.FreeMp3Download : EchoTrackAvailability.TranscodeToMp3)
                : EchoTrackAvailability.Preview30sOnly);
        return track;
    }

    private static int? GetInt(JsonElement el, string prop)
    {
        if (!el.TryGetProperty(prop, out var v)) return null;
        if (v.ValueKind == JsonValueKind.Number && v.TryGetInt32(out var n)) return n;
        if (v.ValueKind == JsonValueKind.String && int.TryParse(v.GetString(), out var s)) return s;
        return null;
    }

    private async Task<List<EchoCuratedPlaylist>> FetchOpenSubsonicPlaylistsAsync(
        Uri baseUri,
        EchoSelfHostedSourceConfig cfg,
        string region,
        HttpClient http,
        CancellationToken ct)
    {
        var list = new List<EchoCuratedPlaylist>();
        try
        {
            using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct);
            linked.CancelAfter(TimeSpan.FromSeconds(7));
            // Android parity: Subsonic token auth md5(password + salt) —
            // plain-password (p=) auth is rejected by modern OpenSubsonic.
            var (salt, token) = SubsonicAuth(cfg.ApiTokenOrPassword);
            var authQuery = $"u={Uri.EscapeDataString(cfg.Username)}&t={token}&s={salt}&v=1.16.1&c=Makaw&f=json";
            var playlistsUrl = new Uri(baseUri, $"/rest/getPlaylists.view?{authQuery}");
            using var resp = await http.GetAsync(playlistsUrl, linked.Token);
            if (!resp.IsSuccessStatusCode) return list;
            using var stream = await resp.Content.ReadAsStreamAsync(linked.Token);
            using var doc = await JsonDocument.ParseAsync(stream, cancellationToken: linked.Token);
            if (!doc.RootElement.TryGetProperty("subsonic-response", out var sub) ||
                !sub.TryGetProperty("playlists", out var pls) ||
                !pls.TryGetProperty("playlist", out var plArr) ||
                plArr.ValueKind != JsonValueKind.Array)
            {
                var randomOnly = await FetchSubsonicRandomAsync(baseUri, authQuery, region, http, linked.Token);
                if (randomOnly is not null) list.Add(randomOnly);
                return list;
            }

            foreach (var pl in plArr.EnumerateArray())
            {
                var id = GetStr(pl, "id");
                var name = GetStr(pl, "name");
                if (string.IsNullOrWhiteSpace(id) || string.IsNullOrWhiteSpace(name)) continue;
                var detailUrl = new Uri(baseUri, $"/rest/getPlaylist.view?id={Uri.EscapeDataString(id)}&{authQuery}");
                using var dResp = await http.GetAsync(detailUrl, linked.Token);
                if (!dResp.IsSuccessStatusCode) continue;
                using var dStream = await dResp.Content.ReadAsStreamAsync(linked.Token);
                using var dDoc = await JsonDocument.ParseAsync(dStream, cancellationToken: linked.Token);
                if (!dDoc.RootElement.TryGetProperty("subsonic-response", out var dSub) ||
                    !dSub.TryGetProperty("playlist", out var dPl) ||
                    !dPl.TryGetProperty("entry", out var entries) ||
                    entries.ValueKind != JsonValueKind.Array)
                    continue;

                var tracks = new List<EchoCatalogTrack>();
                foreach (var e in entries.EnumerateArray())
                {
                    var track = ParseSubsonicEntry(e, baseUri, authQuery, name);
                    if (track is not null) tracks.Add(track);
                }
                list.Add(new EchoCuratedPlaylist($"sub-pl-{id}", name, "Your self-hosted OpenSubsonic playlist", "Self-Hosted", region, DisplayName, tracks.FirstOrDefault()?.CoverArtUrl, SupportsFullMp3: true, tracks));
                if (list.Count >= 6) break;
            }

            // Android parity: "From Your Server" random-songs playlist.
            var random = await FetchSubsonicRandomAsync(baseUri, authQuery, region, http, linked.Token);
            if (random is not null) list.Add(random);
        }
        catch { }
        return list;
    }

    internal static (string Salt, string Token) SubsonicAuth(string password)
    {
        var salt = DateTime.UtcNow.Ticks.ToString("x", CultureInfo.InvariantCulture);
        var hash = MD5.HashData(Encoding.UTF8.GetBytes((password ?? "") + salt));
        var token = Convert.ToHexString(hash).ToLowerInvariant();
        return (salt, token);
    }

    private EchoCatalogTrack? ParseSubsonicEntry(JsonElement e, Uri baseUri, string authQuery, string albumFallback)
    {
        var eid = GetStr(e, "id");
        var eTitle = GetStr(e, "title");
        if (string.IsNullOrWhiteSpace(eid) || string.IsNullOrWhiteSpace(eTitle)) return null;
        var eArtist = GetStr(e, "artist") ?? "Unknown Artist";
        var eAlbum = GetStr(e, "album") ?? albumFallback;
        var eGenre = GetStr(e, "genre") ?? "";
        var eYear = GetInt(e, "year") ?? 0;
        var eDur = GetInt(e, "duration") ?? 0;
        var suffix = GetStr(e, "suffix") ?? "mp3";
        var dlUrl = new Uri(baseUri, $"/rest/stream.view?id={Uri.EscapeDataString(eid)}&{authQuery}").ToString();
        var coverId = GetStr(e, "coverArt");
        var coverUrl = !string.IsNullOrWhiteSpace(coverId)
            ? new Uri(baseUri, $"/rest/getCoverArt.view?id={Uri.EscapeDataString(coverId)}&size=400&{authQuery}").ToString()
            : null;
        return new EchoCatalogTrack(
            $"sub-{eid}",
            eTitle,
            eArtist,
            eAlbum,
            eGenre,
            eYear,
            eDur,
            DisplayName,
            coverUrl,
            dlUrl,
            dlUrl,
            suffix,
            string.Equals(suffix, "mp3", StringComparison.OrdinalIgnoreCase)
                ? EchoTrackAvailability.FreeMp3Download
                : EchoTrackAvailability.TranscodeToMp3);
    }

    private async Task<EchoCuratedPlaylist?> FetchSubsonicRandomAsync(Uri baseUri, string authQuery, string region, HttpClient http, CancellationToken ct)
    {
        try
        {
            var url = new Uri(baseUri, $"/rest/getRandomSongs.view?size=25&{authQuery}");
            using var resp = await http.GetAsync(url, ct);
            if (!resp.IsSuccessStatusCode) return null;
            using var stream = await resp.Content.ReadAsStreamAsync(ct);
            using var doc = await JsonDocument.ParseAsync(stream, cancellationToken: ct);
            if (!doc.RootElement.TryGetProperty("subsonic-response", out var sub) ||
                !sub.TryGetProperty("randomSongs", out var random) ||
                !random.TryGetProperty("song", out var songs) ||
                songs.ValueKind != JsonValueKind.Array)
                return null;
            var tracks = new List<EchoCatalogTrack>();
            foreach (var e in songs.EnumerateArray())
            {
                var track = ParseSubsonicEntry(e, baseUri, authQuery, "");
                if (track is not null) tracks.Add(track);
            }
            if (tracks.Count == 0) return null;
            return new EchoCuratedPlaylist(
                $"subsonic-random-{region}",
                "From Your Server",
                "OpenSubsonic random songs",
                "Self-Hosted",
                region,
                DisplayName,
                tracks[0].CoverArtUrl,
                SupportsFullMp3: true,
                tracks);
        }
        catch { return null; }
    }

    private async Task<List<EchoCuratedPlaylist>> FetchJellyfinPlaylistsAsync(
        Uri baseUri,
        EchoSelfHostedSourceConfig cfg,
        string region,
        HttpClient http,
        CancellationToken ct)
    {
        var list = new List<EchoCuratedPlaylist>();
        try
        {
            using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct);
            linked.CancelAfter(TimeSpan.FromSeconds(7));
            using var req = new HttpRequestMessage(HttpMethod.Get, new Uri(baseUri, $"/Users/{Uri.EscapeDataString(cfg.Username)}/Items?IncludeItemTypes=Playlist&Recursive=true"));
            req.Headers.Add("X-Emby-Token", cfg.ApiTokenOrPassword);
            using var resp = await http.SendAsync(req, linked.Token);
            if (!resp.IsSuccessStatusCode) return list;
            using var stream = await resp.Content.ReadAsStreamAsync(linked.Token);
            using var doc = await JsonDocument.ParseAsync(stream, cancellationToken: linked.Token);
            if (!doc.RootElement.TryGetProperty("Items", out var arr) || arr.ValueKind != JsonValueKind.Array) return list;

            foreach (var pl in arr.EnumerateArray())
            {
                var id = GetStr(pl, "Id");
                var name = GetStr(pl, "Name");
                if (string.IsNullOrWhiteSpace(id) || string.IsNullOrWhiteSpace(name)) continue;
                using var itemsReq = new HttpRequestMessage(HttpMethod.Get, new Uri(baseUri, $"/Playlists/{Uri.EscapeDataString(id)}/Items?UserId={Uri.EscapeDataString(cfg.Username)}"));
                itemsReq.Headers.Add("X-Emby-Token", cfg.ApiTokenOrPassword);
                using var iResp = await http.SendAsync(itemsReq, linked.Token);
                if (!iResp.IsSuccessStatusCode) continue;
                using var iStream = await iResp.Content.ReadAsStreamAsync(linked.Token);
                using var iDoc = await JsonDocument.ParseAsync(iStream, cancellationToken: linked.Token);
                if (!iDoc.RootElement.TryGetProperty("Items", out var tracksArr) || tracksArr.ValueKind != JsonValueKind.Array) continue;

                var tracks = new List<EchoCatalogTrack>();
                foreach (var tr in tracksArr.EnumerateArray())
                {
                    var tid = GetStr(tr, "Id");
                    var title = GetStr(tr, "Name");
                    if (string.IsNullOrWhiteSpace(tid) || string.IsNullOrWhiteSpace(title)) continue;
                    var artist = tr.TryGetProperty("Artists", out var aArr) && aArr.ValueKind == JsonValueKind.Array && aArr.GetArrayLength() > 0
                        ? aArr[0].GetString() ?? "Unknown Artist" : "Unknown Artist";
                    var album = GetStr(tr, "Album") ?? name;
                    var dlUrl = new Uri(baseUri, $"/Items/{Uri.EscapeDataString(tid)}/Download?api_key={Uri.EscapeDataString(cfg.ApiTokenOrPassword)}").ToString();
                    tracks.Add(new EchoCatalogTrack($"jf-{tid}", title, artist, album, "", 0, 0, DisplayName, null, dlUrl, dlUrl, "mp3", EchoTrackAvailability.FreeMp3Download));
                }
                list.Add(new EchoCuratedPlaylist($"jf-pl-{id}", name, "Your self-hosted Jellyfin playlist", "Self-Hosted", region, DisplayName, null, SupportsFullMp3: true, tracks));
                if (list.Count >= 6) break;
            }
        }
        catch { }
        return list;
    }

    private static string? GetStr(JsonElement el, string prop) =>
        el.TryGetProperty(prop, out var val) && val.ValueKind == JsonValueKind.String ? val.GetString() : null;
}

internal static class BuiltInOfflineCuratedCatalog
{
    internal static IReadOnlyList<EchoCuratedPlaylist> GetCuratedPlaylists(string region)
    {
        var ngShowcase = new EchoCuratedPlaylist(
            "curated-afrobeats-ng",
            "Afrobeats & Lagos Essentials",
            "Curated spotlight matched against your Echo library · add free/self-hosted sources for full MP3s",
            "Afrobeats",
            "NG",
            "Makaw Curated Charts",
            null,
            SupportsFullMp3: false,
            [
                new EchoCatalogTrack("cur-ng-1", "Last Last", "Burna Boy", "Love, Damini", "Afrobeats", 2022, 172, "Curated Charts", null, null, null, "mp3", EchoTrackAvailability.Preview30sOnly, SearchQueryFallback: "Burna Boy Last Last official music video"),
                new EchoCatalogTrack("cur-ng-2", "Essence", "Wizkid (feat. Tems)", "Made in Lagos", "Afrobeats", 2020, 248, "Curated Charts", null, null, null, "mp3", EchoTrackAvailability.Preview30sOnly, SearchQueryFallback: "Wizkid Essence Tems official music video"),
                new EchoCatalogTrack("cur-ng-3", "Calm Down", "Rema", "Rave & Roses", "Afrobeats", 2022, 219, "Curated Charts", null, null, null, "mp3", EchoTrackAvailability.Preview30sOnly, SearchQueryFallback: "Rema Calm Down official music video"),
                new EchoCatalogTrack("cur-ng-4", "Unavailable", "Davido", "Timeless", "Afrobeats", 2023, 169, "Curated Charts", null, null, null, "mp3", EchoTrackAvailability.Preview30sOnly, SearchQueryFallback: "Davido Unavailable official music video"),
            ]);

        var lofiFocus = new EchoCuratedPlaylist(
            "curated-lofi-focus",
            "Deep Focus · Lo-Fi & Ambient",
            "Study beats, warm tape textures & ambient instrumentals",
            "Lo-Fi",
            region,
            "Makaw Curated Charts",
            null,
            SupportsFullMp3: false,
            [
                new EchoCatalogTrack("cur-lf-1", "Midnight Harbor", "Lofi Echo Ensemble", "Late Night Coding", "Lo-Fi", 2025, 195, "Curated Charts", null, null, null, null, EchoTrackAvailability.Preview30sOnly),
                new EchoCatalogTrack("cur-lf-2", "Rain on Cedar", "Kaito Wave", "Timber & Vinyl", "Ambient", 2024, 212, "Curated Charts", null, null, null, null, EchoTrackAvailability.Preview30sOnly),
                new EchoCatalogTrack("cur-lf-3", "Velvet Desk Lamp", "Sora Tapes", "Quiet Desk", "Lo-Fi", 2025, 164, "Curated Charts", null, null, null, null, EchoTrackAvailability.Preview30sOnly),
            ]);

        var classicalFocus = new EchoCuratedPlaylist(
            "curated-classical-public",
            "Public Domain Concert Hall",
            "Timeless chamber & solo piano repertoire",
            "Classical",
            region,
            "Makaw Curated Charts",
            null,
            SupportsFullMp3: false,
            [
                new EchoCatalogTrack("cur-cl-1", "Clair de Lune", "Claude Debussy", "Suite Bergamasque", "Classical", 1905, 304, "Curated Charts", null, null, null, null, EchoTrackAvailability.Preview30sOnly),
                new EchoCatalogTrack("cur-cl-2", "Gymnopedie No. 1", "Erik Satie", "Trois Gymnopedies", "Classical", 1888, 189, "Curated Charts", null, null, null, null, EchoTrackAvailability.Preview30sOnly),
            ]);

        var electronicSynth = new EchoCuratedPlaylist(
            "curated-electronic-night",
            "Night Drive · Electronic & Synth",
            "Curated synthwave & melodic house selections",
            "Electronic",
            region,
            "Makaw Curated Charts",
            null,
            SupportsFullMp3: false,
            [
                new EchoCatalogTrack("cur-el-1", "Chrome Horizon", "Northline", "Pulse Telemetry", "Electronic", 2025, 224, "Curated Charts", null, null, null, null, EchoTrackAvailability.Preview30sOnly),
                new EchoCatalogTrack("cur-el-2", "Neon Tide", "Vektor Mono", "Afterhours", "Electronic", 2024, 206, "Curated Charts", null, null, null, null, EchoTrackAvailability.Preview30sOnly),
            ]);

        if (region.Equals("NG", StringComparison.OrdinalIgnoreCase))
            return [ngShowcase, lofiFocus, electronicSynth, classicalFocus];
        return [lofiFocus, ngShowcase, electronicSynth, classicalFocus];
    }
}

/// <summary>
/// Playable offline charts built from the local Echo library:
/// Most Played, Recently Played, and Favorites (all resolve to local
/// files, so every row plays immediately with zero network).
/// Port of Android `EchoLocalCharts` (e07be07). Windows has no heart-toggle
/// favorites store, so callers pass favorite paths from a user playlist
/// named "Favorites" when one exists; the chart is omitted when empty.
/// </summary>
internal static class EchoLocalCharts
{
    internal static IReadOnlyList<EchoCuratedPlaylist> Build(
        IReadOnlyList<MusicTrack> tracks,
        IReadOnlyDictionary<string, int> playCounts,
        IReadOnlyDictionary<string, DateTimeOffset> lastPlayedUtc,
        IReadOnlySet<string>? favoritePaths,
        string region)
    {
        if (tracks.Count == 0) return [];

        EchoCatalogTrack ToTrack(MusicTrack t) => new(
            $"local-{t.Path.GetHashCode(StringComparison.OrdinalIgnoreCase):x}",
            string.IsNullOrWhiteSpace(t.Title) ? t.FileName : t.Title,
            string.IsNullOrWhiteSpace(t.Artist) ? "Unknown Artist" : t.Artist,
            string.Equals(t.Album, "Unknown Album", StringComparison.OrdinalIgnoreCase) ? "" : t.Album,
            t.Genre,
            (int)t.Year,
            t.Duration is { } d ? (int)d.TotalSeconds : 0,
            "Your Library",
            CoverArtUrl: null,
            PreviewUrl: null,
            DownloadUrl: null,
            SourceFormat: null,
            EchoTrackAvailability.InLocalLibrary,
            ResolvedLocalPath: t.Path);

        EchoCuratedPlaylist Chart(string id, string title, IEnumerable<MusicTrack> items) => new(
            id,
            title,
            "From your library · plays offline",
            "Your Library",
            region,
            "Your Library",
            CoverArtUrl: null,
            SupportsFullMp3: false,
            items.Select(ToTrack).ToList());

        int PlayCountOf(MusicTrack t) => playCounts.TryGetValue(t.Path, out var c) ? c : 0;
        DateTimeOffset LastPlayedOf(MusicTrack t) => lastPlayedUtc.TryGetValue(t.Path, out var parsed) ? parsed : DateTimeOffset.MinValue;

        var outList = new List<EchoCuratedPlaylist>();
        var mostPlayed = tracks.Where(t => PlayCountOf(t) > 0)
            .OrderByDescending(PlayCountOf)
            .ThenBy(t => t.Title, StringComparer.OrdinalIgnoreCase)
            .Take(25).ToList();
        if (mostPlayed.Count > 0)
            outList.Add(Chart("local-most-played", "Most Played", mostPlayed));

        var recent = tracks.Where(t => LastPlayedOf(t) > DateTimeOffset.MinValue)
            .OrderByDescending(LastPlayedOf)
            .Take(25).ToList();
        if (recent.Count > 0)
            outList.Add(Chart("local-recent", "Recently Played", recent));

        if (favoritePaths is { Count: > 0 })
        {
            var favorites = tracks.Where(t => favoritePaths.Contains(t.Path)).Take(25).ToList();
            if (favorites.Count > 0)
                outList.Add(Chart("local-favorites", "Favorites", favorites));
        }
        return outList;
    }
}

internal static partial class EchoLibraryResolver
{
    private static readonly Regex StripFeatRegex = new(@"\s*[\(\[]\s*(?:feat\.?|ft\.?|featuring|official\s+(?:audio|video|lyric\s+video|music\s+video)|lyrics?|remastered[^\)\]]*)\b[^\)\]]*[\)\]]", RegexOptions.IgnoreCase | RegexOptions.Compiled);
    private static readonly Regex NonAlphaNumRegex = new(@"[^a-z0-9]+", RegexOptions.Compiled);

    internal static string NormalizePart(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return "";
        var stripped = StripFeatRegex.Replace(text.Trim().ToLowerInvariant(), " ");
        return NonAlphaNumRegex.Replace(FoldDiacritics(stripped), " ").Trim().Replace("  ", " ");
    }

    /// <summary>Diacritic folding parity with Android EchoLibraryResolver
    /// (_fold map): à→a, æ→ae, ß→ss, ø→o… so "Beyoncé" matches "Beyonce".</summary>
    internal static string FoldDiacritics(string text)
    {
        var sb = new StringBuilder(text.Length);
        foreach (var ch in text.Normalize(System.Text.NormalizationForm.FormD))
        {
            var cat = CharUnicodeInfo.GetUnicodeCategory(ch);
            if (cat == UnicodeCategory.NonSpacingMark) continue;
            sb.Append(ch switch
            {
                'æ' => "ae",
                'œ' => "oe",
                'ß' => "ss",
                'ø' => "o",
                'đ' => "d",
                'ł' => "l",
                _ => ch.ToString(),
            });
        }
        return sb.ToString().Normalize(System.Text.NormalizationForm.FormC);
    }

    internal static string NormalizeMatchKey(string? artist, string? title) =>
        $"{NormalizePart(artist)}|{NormalizePart(title)}";

    internal static IReadOnlyList<EchoCuratedPlaylist> ResolvePlaylists(
        IReadOnlyList<EchoCuratedPlaylist> playlists,
        IReadOnlyList<MusicTrack> localTracks,
        IReadOnlySet<string>? downloadedTrackIds = null,
        IReadOnlyDictionary<string, string>? downloadedByKey = null)
    {
        if (playlists.Count == 0) return [];
        var byArtistTitle = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        var byTitleOnly = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (var t in localTracks)
        {
            if (string.IsNullOrWhiteSpace(t.Path)) continue;
            var fullKey = NormalizeMatchKey(t.Artist, t.Title);
            if (!string.IsNullOrWhiteSpace(fullKey) && !byArtistTitle.ContainsKey(fullKey))
                byArtistTitle[fullKey] = t.Path;
            var titleKey = NormalizePart(t.Title);
            if (!string.IsNullOrWhiteSpace(titleKey) && !byTitleOnly.ContainsKey(titleKey))
                byTitleOnly[titleKey] = t.Path;
        }

        var result = new List<EchoCuratedPlaylist>(playlists.Count);
        foreach (var pl in playlists)
        {
            var resolvedTracks = new List<EchoCatalogTrack>(pl.Tracks.Count);
            foreach (var tr in pl.Tracks)
            {
                string? matchedPath = tr.ResolvedLocalPath;
                if (matchedPath is null && localTracks.Count > 0)
                {
                    var key = NormalizeMatchKey(tr.Artist, tr.Title);
                    if (!byArtistTitle.TryGetValue(key, out matchedPath))
                    {
                        var normTitle = NormalizePart(tr.Title);
                        if (byTitleOnly.TryGetValue(normTitle, out var candidate))
                        {
                            var trackObj = localTracks.FirstOrDefault(x => string.Equals(x.Path, candidate, StringComparison.OrdinalIgnoreCase));
                            if (trackObj is not null &&
                                (string.IsNullOrWhiteSpace(trackObj.Artist) ||
                                 NormalizePart(tr.Artist).Contains(NormalizePart(trackObj.Artist), StringComparison.Ordinal) ||
                                 NormalizePart(trackObj.Artist).Contains(NormalizePart(tr.Artist), StringComparison.Ordinal)))
                            {
                                matchedPath = candidate;
                            }
                        }
                    }
                }
                var isDl = tr.IsDownloaded || (downloadedTrackIds is not null && downloadedTrackIds.Contains(tr.Id));
                // Android _markDownloaded parity: completed/skipped download
                // jobs link their saved file onto the catalog track so the
                // row plays offline and shows Downloaded immediately.
                if (!isDl && downloadedByKey is not null &&
                    downloadedByKey.TryGetValue(NormalizeMatchKey(tr.Artist, tr.Title), out var downloadedPath) &&
                    !string.IsNullOrWhiteSpace(downloadedPath) && File.Exists(downloadedPath))
                {
                    isDl = true;
                    if (string.IsNullOrWhiteSpace(matchedPath)) matchedPath = downloadedPath;
                }
                var avail = !string.IsNullOrWhiteSpace(matchedPath) && tr.Availability == EchoTrackAvailability.Preview30sOnly
                    ? EchoTrackAvailability.InLocalLibrary
                    : tr.Availability;
                resolvedTracks.Add(tr with { ResolvedLocalPath = matchedPath, Availability = avail, IsDownloaded = isDl });
            }
            result.Add(pl with { Tracks = resolvedTracks });
        }
        return result;
    }

    internal static string WritePlaylistM3u8(
        string destinationFolder,
        string playlistTitle,
        IReadOnlyList<(string Title, string Artist, int DurationSeconds, string FilePath)> entries)
    {
        Directory.CreateDirectory(destinationFolder);
        var safeName = EchoPlaylistDownloadManager.SanitizeSegment(playlistTitle, "Echo Playlist") + ".m3u8";
        if (FileExclusionFilter.ShouldExclude(safeName) || !BrowserDownloadName.IsAllowed(safeName))
            safeName = "Echo Playlist.m3u8";

        var outPath = Path.Combine(destinationFolder, safeName);
        var sb = new StringBuilder();
        sb.AppendLine("#EXTM3U");
        foreach (var e in entries)
        {
            if (string.IsNullOrWhiteSpace(e.FilePath) || FileExclusionFilter.ShouldExclude(e.FilePath)) continue;
            var sec = e.DurationSeconds > 0 ? e.DurationSeconds : -1;
            sb.Append("#EXTINF:").Append(sec).Append(',').Append(e.Artist).Append(" - ").AppendLine(e.Title);
            var linePath = e.FilePath.StartsWith(destinationFolder, StringComparison.OrdinalIgnoreCase)
                ? Path.GetRelativePath(destinationFolder, e.FilePath)
                : e.FilePath;
            sb.AppendLine(linePath);
        }
        var tmp = outPath + "." + Guid.NewGuid().ToString("N")[..8] + ".tmp";
        File.WriteAllText(tmp, sb.ToString(), new UTF8Encoding(encoderShouldEmitUTF8Identifier: false));
        File.Move(tmp, outPath, overwrite: true);
        return outPath;
    }
}

internal static class EchoDiscoverCatalogService
{
    // Android parity: 6-hour chart cache per region (cache key v6 — bumped
    // on every parser change so stale pre-fix payloads never stick).
    internal const int CacheSchemaVersion = 6;
    private static readonly TimeSpan CacheTtl = TimeSpan.FromHours(6);

    internal static string CachePath(string profilePath, string region)
    {
        var safeRegion = string.IsNullOrWhiteSpace(region) ? "global" : region.Trim().ToLowerInvariant();
        return Path.Combine(profilePath, $"echo-discover-cache-v{CacheSchemaVersion}-{safeRegion}.json");
    }

    internal static EchoDiscoverCacheSnapshot? LoadCached(string profilePath, string region, bool ignoreExpiry = false)
    {
        if (string.IsNullOrWhiteSpace(profilePath)) return null;
        try
        {
            var path = CachePath(profilePath, region);
            if (!File.Exists(path)) return null;
            var snap = JsonSerializer.Deserialize<EchoDiscoverCacheSnapshot>(File.ReadAllText(path));
            if (snap is null) return null;
            if (!ignoreExpiry && DateTimeOffset.UtcNow - snap.FetchedAtUtc > CacheTtl)
                return null;
            return snap;
        }
        catch { return null; }
    }

    internal static void SaveCache(string profilePath, EchoDiscoverCacheSnapshot snapshot)
    {
        if (string.IsNullOrWhiteSpace(profilePath)) return;
        try
        {
            Directory.CreateDirectory(profilePath);
            var path = CachePath(profilePath, snapshot.Region);
            var tmp = path + ".tmp";
            File.WriteAllText(tmp, JsonSerializer.Serialize(snapshot));
            File.Move(tmp, path, overwrite: true);
        }
        catch { }
    }

    internal static async Task<(IReadOnlyList<EchoCuratedPlaylist> Playlists, string StatusSummary, bool FromCache)> FetchAllAsync(
        string profilePath,
        string region,
        bool offlineMode,
        bool forceRefresh,
        IReadOnlyList<MusicTrack> localTracks,
        IReadOnlySet<string>? downloadedIds,
        HttpClient http,
        CancellationToken ct,
        IReadOnlyList<EchoCuratedPlaylist>? localCharts = null,
        IReadOnlyDictionary<string, string>? downloadedByKey = null)
    {
        var selfConfig = EchoSelfHostedConfigStore.Load(profilePath);
        var selfPlaylists = !offlineMode && selfConfig is not null
            ? await new CustomAndSelfHostedProvider(selfConfig).FetchAsync(region, http, ct)
            : [];

        // BuiltIn provider parity: playable local-library charts replace the
        // static offline collections when the library has play history.
        var builtIn = localCharts is { Count: > 0 }
            ? localCharts
            : BuiltInOfflineCuratedCatalog.GetCuratedPlaylists(region);

        if (offlineMode)
        {
            var cachedOffline = LoadCached(profilePath, region, ignoreExpiry: true);
            var combined = MergePlaylists(selfPlaylists, cachedOffline?.Playlists ?? [], builtIn);
            var resolved = EchoLibraryResolver.ResolvePlaylists(combined, localTracks, downloadedIds, downloadedByKey);
            return (resolved, cachedOffline is not null ? "Offline Mode · serving cached charts & curated lists" : "Offline Mode · curated lists", true);
        }

        if (!forceRefresh && LoadCached(profilePath, region, ignoreExpiry: false) is { } warm && warm.Playlists.Count > 0)
        {
            var combined = MergePlaylists(selfPlaylists, warm.Playlists, localCharts ?? []);
            var resolved = EchoLibraryResolver.ResolvePlaylists(combined, localTracks, downloadedIds, downloadedByKey);
            return (resolved, $"Loaded {resolved.Count} live playlists (cached + self-hosted)", true);
        }

        IEchoCatalogProvider[] providers =
        [
            new YouTubeCuratedCatalogProvider(),
            new AudiusDownloadableProvider(),
            new DeezerChartCatalogProvider(),
            new AppleRssChartProvider(),
            new InternetArchiveAudioProvider(),
        ];

        var results = await Task.WhenAll(providers.Select(p => p.FetchAsync(region, http, ct)));
        var livePlaylists = new List<EchoCuratedPlaylist>();
        foreach (var batch in results) livePlaylists.AddRange(batch);

        if (livePlaylists.Count > 0)
        {
            SaveCache(profilePath, new EchoDiscoverCacheSnapshot(DateTimeOffset.UtcNow, region, livePlaylists));
        }

        var fallback = localCharts is { Count: > 0 } ? localCharts : livePlaylists.Count == 0 ? builtIn : [];
        var merged = MergePlaylists(selfPlaylists, livePlaylists, fallback);
        var resolvedAll = EchoLibraryResolver.ResolvePlaylists(merged, localTracks, downloadedIds, downloadedByKey);
        var dlCount = resolvedAll.Sum(p => p.DownloadableCount);
        var liveStatus = livePlaylists.Count > 0
            ? $"Live charts ready · {resolvedAll.Count} playlists ({dlCount} downloadable tracks)"
            : $"Curated & self-hosted catalog · {resolvedAll.Count} playlists ({dlCount} downloadable tracks)";
        return (resolvedAll, liveStatus, false);
    }

    /// <summary>Cross-source song search (YouTube + Deezer + Audius +
    /// iTunes) as one combined, library-resolved playlist.</summary>
    internal static async Task<EchoCuratedPlaylist> SearchDiscoverAsync(
        string query,
        string region,
        IReadOnlyList<MusicTrack> localTracks,
        IReadOnlySet<string>? downloadedIds,
        IReadOnlyDictionary<string, string>? downloadedByKey,
        HttpClient http,
        CancellationToken ct)
    {
        var found = await YouTubeCuratedCatalogProvider.SearchLiveAsync(query, region, http, ct);
        var playlist = found ?? new EchoCuratedPlaylist(
            $"search-{(query ?? "").Trim()}",
            string.IsNullOrWhiteSpace(query) ? "Results" : $"Results for \"{query.Trim()}\"",
            "0 tracks",
            "Search",
            "Search",
            "Discover Search",
            null,
            SupportsFullMp3: false,
            []);
        var resolved = EchoLibraryResolver.ResolvePlaylists([playlist], localTracks, downloadedIds, downloadedByKey);
        return resolved[0];
    }

    /// <summary>Full-track genre section: YouTube search merged with Audius
    /// trending/search (full streams) and Internet Archive term matches
    /// (direct downloads), de-duplicated by normalized title|artist.</summary>
    internal static async Task<EchoCuratedPlaylist> FetchGenreAsync(
        string label,
        IReadOnlyList<MusicTrack> localTracks,
        IReadOnlySet<string>? downloadedIds,
        IReadOnlyDictionary<string, string>? downloadedByKey,
        HttpClient http,
        CancellationToken ct)
    {
        var tracks = new List<EchoCatalogTrack>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        void AddAll(IEnumerable<EchoCatalogTrack> items)
        {
            foreach (var t in items)
            {
                if (seen.Add(EchoLibraryResolver.NormalizeMatchKey(t.Artist, t.Title)))
                    tracks.Add(t);
            }
        }

        // Sources in parallel (was sequential — genre view could stay on
        // "Loading…" for 30–60 s with nothing on screen). Order preserved
        // for de-duplication: YouTube, then Audius, then Internet Archive.
        var ytTask = SafeTracksAsync(() => YouTubeCuratedCatalogProvider.FetchGenreTracksAsync(label, http, ct));
        var audiusTask = SafeTracksAsync(() => AudiusDownloadableProvider.FetchGenreTracksAsync(label, http, ct));
        var iaTask = SafeTracksAsync(() => InternetArchiveAudioProvider.FetchByTermAsync(label, http, ct));
        AddAll(await ytTask);
        AddAll(await audiusTask);
        AddAll(await iaTask);

        var playlist = new EchoCuratedPlaylist(
            $"genre-{label}",
            label,
            $"{tracks.Count} full tracks · YouTube, Audius & IA",
            "Genre",
            "Genre",
            "YouTube + Audius + Internet Archive",
            tracks.FirstOrDefault()?.CoverArtUrl,
            SupportsFullMp3: tracks.Any(t => t.CanDownloadMp3),
            tracks);
        var resolved = EchoLibraryResolver.ResolvePlaylists([playlist], localTracks, downloadedIds, downloadedByKey);
        return resolved[0];
    }

    /// <summary>Genre view: real YouTube playlists for the genre (expanded
    /// into individual tracks) followed by the merged full-track section.</summary>
    internal static async Task<IReadOnlyList<EchoCuratedPlaylist>> FetchGenrePlaylistsAsync(
        string label,
        string region,
        IReadOnlyList<MusicTrack> localTracks,
        IReadOnlySet<string>? downloadedIds,
        IReadOnlyDictionary<string, string>? downloadedByKey,
        HttpClient http,
        CancellationToken ct)
    {
        var outList = new List<EchoCuratedPlaylist>();
        try
        {
            var ytPlaylists = await YouTubeCuratedCatalogProvider.FetchPlaylistCategoryAsync(label, region, http, ct, maxPlaylists: 3, maxTracks: 60);
            if (ytPlaylists.Count > 0)
                outList.AddRange(EchoLibraryResolver.ResolvePlaylists(ytPlaylists, localTracks, downloadedIds, downloadedByKey));
        }
        catch { }
        outList.Add(await FetchGenreAsync(label, localTracks, downloadedIds, downloadedByKey, http, ct));
        return outList;
    }

    /// <summary>Playlist template view: "Best of &lt;artiste&gt;", "Top
    /// &lt;genre&gt; songs of &lt;year&gt;", "Award winning songs…" — real
    /// YouTube playlists expanded into individual tracks.</summary>
    internal static async Task<IReadOnlyList<EchoCuratedPlaylist>> FetchPlaylistTemplateAsync(
        string template,
        string region,
        IReadOnlyList<MusicTrack> localTracks,
        IReadOnlySet<string>? downloadedIds,
        IReadOnlyDictionary<string, string>? downloadedByKey,
        HttpClient http,
        CancellationToken ct)
    {
        try
        {
            var lists = await YouTubeCuratedCatalogProvider.FetchTemplateAsync(template, region, http, ct);
            return EchoLibraryResolver.ResolvePlaylists(lists, localTracks, downloadedIds, downloadedByKey);
        }
        catch { return []; }
    }

    internal static async Task<(string? LocalFilePath, string? MimeType, string? Error)> ResolvePlayableAudioAsync(
        EchoCatalogTrack track,
        string cacheDir,
        HttpClient http,
        CancellationToken ct)
    {
        if (!string.IsNullOrWhiteSpace(track.ResolvedLocalPath) && File.Exists(track.ResolvedLocalPath))
            return (track.ResolvedLocalPath, InferMime(track.ResolvedLocalPath), null);

        Directory.CreateDirectory(cacheDir);
        var safeStem = EchoPlaylistDownloadManager.SanitizeSegment(track.Id, "preview");
        foreach (var candidateExt in new[] { ".m4a", ".mp3" })
        {
            var existing = Path.Combine(cacheDir, safeStem + candidateExt);
            if (File.Exists(existing) && new FileInfo(existing).Length > 4096)
                return (existing, InferMime(existing), null);
        }

        // 1. Direct HTTP audio stream (Audius, Archive.org, Self-Hosted, Deezer 30s preview)
        var directUrl = !string.IsNullOrWhiteSpace(track.DownloadUrl) ? track.DownloadUrl : track.PreviewUrl;
        if (!string.IsNullOrWhiteSpace(directUrl))
        {
            try
            {
                using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct);
                linked.CancelAfter(TimeSpan.FromSeconds(25));
                using var resp = await http.GetAsync(directUrl, linked.Token);
                if (resp.IsSuccessStatusCode)
                {
                    var bytes = await resp.Content.ReadAsByteArrayAsync(linked.Token);
                    if (bytes.Length > 4096)
                    {
                        // Name by sniffed container (streams lie about format
                        // often enough: AAC/MP4 payloads served as .mp3).
                        var sniffedExt = EchoAudioSniffer.ExtensionFor(EchoAudioSniffer.Sniff(bytes.AsSpan(0, Math.Min(bytes.Length, 16))));
                        var ext = sniffedExt.Length > 0 ? sniffedExt : track.SourceFormat?.Equals("m4a", StringComparison.OrdinalIgnoreCase) == true ? ".m4a" : ".mp3";
                        var outPath = Path.Combine(cacheDir, safeStem + ext);
                        var tmp = outPath + ".tmp";
                        await File.WriteAllBytesAsync(tmp, bytes, linked.Token);
                        File.Move(tmp, outPath, overwrite: true);
                        return (outPath, InferMime(outPath), null);
                    }
                }
            }
            catch (Exception ex) when (ex is not OperationCanceledException) { }
        }

        // 2. Full-song extraction via yt-dlp (YouTube tracks & chart fallbacks)
        if (MediaEngineLocator.FindYtDlpPath() is { } ytDlp && track.HasExtractionSource)
        {
            var target = !string.IsNullOrWhiteSpace(track.VideoId)
                ? $"https://www.youtube.com/watch?v={track.VideoId}"
                : (!string.IsNullOrWhiteSpace(track.PageUrl)
                    ? track.PageUrl
                    : $"ytsearch1:{track.SearchQueryFallback ?? $"{track.Artist} {track.Title} official music video"}");

            var stemOut = Path.Combine(cacheDir, safeStem + ".ytdl");
            var psi = new ProcessStartInfo(ytDlp)
            {
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
            };
            psi.ArgumentList.Add("--no-playlist");
            psi.ArgumentList.Add("--no-warnings");
            psi.ArgumentList.Add("-f");
            // Audio-only formats only: the trailing /best fallback could
            // yield a combined MP4, which the Echo audio player rejects.
            // Video files belong to Cinema (routed by the caller).
            psi.ArgumentList.Add("bestaudio[ext=m4a]/bestaudio");
            psi.ArgumentList.Add("-o");
            psi.ArgumentList.Add($"{stemOut}.%(ext)s");
            if (MediaSnifferService.FindFfmpegPath() is { } ff && Path.GetDirectoryName(ff) is { } ffDir)
            {
                psi.ArgumentList.Add("--ffmpeg-location");
                psi.ArgumentList.Add(ffDir);
            }
            psi.ArgumentList.Add(target);

            try
            {
                using var proc = Process.Start(psi);
                if (proc is null) return (null, null, "Could not start yt-dlp.");
                using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct);
                linked.CancelAfter(TimeSpan.FromSeconds(45));
                _ = proc.StandardOutput.ReadToEndAsync(linked.Token);
                var errTask = proc.StandardError.ReadToEndAsync(linked.Token);
                await proc.WaitForExitAsync(linked.Token);

                var produced = Directory.EnumerateFiles(cacheDir, safeStem + ".ytdl.*")
                    .FirstOrDefault(p => !p.EndsWith(".part", StringComparison.OrdinalIgnoreCase) && new FileInfo(p).Length > 4096);
                if (proc.ExitCode == 0 && !string.IsNullOrEmpty(produced))
                {
                    // Name by sniffed container, not yt-dlp's guess: opus in
                    // webm/ogg must not be renamed to .m4a/.mp3.
                    var sniffedExt = EchoAudioSniffer.ExtensionFor(EchoAudioSniffer.SniffFile(produced));
                    var ext = sniffedExt.Length > 0 ? sniffedExt : Path.GetExtension(produced).ToLowerInvariant();
                    if (ext is not (".m4a" or ".mp3" or ".aac" or ".ogg" or ".flac" or ".wav" or ".webm")) ext = ".m4a";
                    var finalCache = Path.Combine(cacheDir, safeStem + ext);
                    File.Move(produced, finalCache, overwrite: true);
                    return (finalCache, InferMime(finalCache), null);
                }
                var errText = await errTask;
                return (null, null, string.IsNullOrWhiteSpace(errText) ? "yt-dlp audio fetch failed." : errText.Trim().Split('\n').LastOrDefault());
            }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                return (null, null, ex.Message);
            }
        }

        return (null, null, track.HasExtractionSource
            ? "Install Media Engine (⚡ Engine) in Discover toolbar to play & download YouTube tracks."
            : "No playable audio stream available for this chart item.");
    }

    private static string InferMime(string path) =>
        Path.GetExtension(path).ToLowerInvariant() switch
        {
            ".m4a" or ".mp4" => "audio/mp4",
            ".aac" => "audio/aac",
            ".ogg" or ".opus" => "audio/ogg",
            ".webm" => "audio/webm",
            ".flac" => "audio/flac",
            ".wav" => "audio/wav",
            _ => "audio/mpeg",
        };

    private static async Task<List<EchoCatalogTrack>> SafeTracksAsync(Func<Task<List<EchoCatalogTrack>>> fetch)
    {
        try { return await fetch(); }
        catch { return []; }
    }

    private static List<EchoCuratedPlaylist> MergePlaylists(
        IReadOnlyList<EchoCuratedPlaylist> primary,
        IReadOnlyList<EchoCuratedPlaylist> secondary,
        IReadOnlyList<EchoCuratedPlaylist> fallback)
    {
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var merged = new List<EchoCuratedPlaylist>();
        foreach (var list in new[] { primary, secondary, fallback })
        {
            foreach (var pl in list)
            {
                if (seen.Add(pl.Id)) merged.Add(pl);
            }
        }
        return merged;
    }
}

/// <summary>
/// Sniffs the real audio container from file bytes. The old MP3 check
/// (`FF Ex` frame-sync mask) also matched AAC ADTS frames, so AAC/MP4
/// downloads were saved as `.mp3` and then failed to play in Echo.
/// </summary>
internal enum EchoAudioContainer { Unknown, Mp3, Mp4, Aac, Ogg, Flac, Wav, Webm }

internal static class EchoAudioSniffer
{
    internal static EchoAudioContainer Sniff(ReadOnlySpan<byte> head)
    {
        if (head.Length >= 3 && head[0] == (byte)'I' && head[1] == (byte)'D' && head[2] == (byte)'3')
            return EchoAudioContainer.Mp3;
        if (head.Length >= 8 && head[4] == (byte)'f' && head[5] == (byte)'t' && head[6] == (byte)'y' && head[7] == (byte)'p')
            return EchoAudioContainer.Mp4;
        if (head.Length >= 4 && head[0] == (byte)'O' && head[1] == (byte)'g' && head[2] == (byte)'g' && head[3] == (byte)'S')
            return EchoAudioContainer.Ogg;
        if (head.Length >= 4 && head[0] == (byte)'f' && head[1] == (byte)'L' && head[2] == (byte)'a' && head[3] == (byte)'C')
            return EchoAudioContainer.Flac;
        if (head.Length >= 12 && head[0] == (byte)'R' && head[1] == (byte)'I' && head[2] == (byte)'F' && head[3] == (byte)'F' &&
            head[8] == (byte)'W' && head[9] == (byte)'A' && head[10] == (byte)'V' && head[11] == (byte)'E')
            return EchoAudioContainer.Wav;
        if (head.Length >= 4 && head[0] == 0x1A && head[1] == 0x45 && head[2] == 0xDF && head[3] == 0xA3)
            return EchoAudioContainer.Webm;
        if (head.Length >= 2 && head[0] == 0xFF)
        {
            // MPEG Layer III frame sync (excludes ADTS AAC 0xF1/0xF9).
            if (head[1] is 0xFB or 0xF3 or 0xF2 or 0xFA or 0xEA or 0xE2)
                return EchoAudioContainer.Mp3;
            if (head[1] is 0xF1 or 0xF9)
                return EchoAudioContainer.Aac;
        }
        return EchoAudioContainer.Unknown;
    }

    internal static EchoAudioContainer SniffFile(string path)
    {
        try
        {
            using var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read);
            Span<byte> head = stackalloc byte[16];
            var read = fs.Read(head);
            return read > 0 ? Sniff(head[..read]) : EchoAudioContainer.Unknown;
        }
        catch { return EchoAudioContainer.Unknown; }
    }

    internal static string ExtensionFor(EchoAudioContainer container) => container switch
    {
        EchoAudioContainer.Mp3 => ".mp3",
        EchoAudioContainer.Mp4 => ".m4a",
        EchoAudioContainer.Aac => ".aac",
        EchoAudioContainer.Ogg => ".ogg",
        EchoAudioContainer.Flac => ".flac",
        EchoAudioContainer.Wav => ".wav",
        EchoAudioContainer.Webm => ".webm",
        _ => "",
    };

    internal static string MimeFor(EchoAudioContainer container) => container switch
    {
        EchoAudioContainer.Mp3 => "audio/mpeg",
        EchoAudioContainer.Mp4 => "audio/mp4",
        EchoAudioContainer.Aac => "audio/aac",
        EchoAudioContainer.Ogg => "audio/ogg",
        EchoAudioContainer.Flac => "audio/flac",
        EchoAudioContainer.Wav => "audio/wav",
        EchoAudioContainer.Webm => "audio/webm",
        _ => "audio/mpeg",
    };

    /// <summary>Native-save extension from the actual bytes, falling back
    /// to the declared source format only when sniffing is inconclusive.</summary>
    internal static string NativeExtensionFor(string path, string? sourceFormat)
    {
        var sniffed = ExtensionFor(SniffFile(path));
        if (sniffed.Length > 0) return sniffed;
        var fmt = (sourceFormat ?? "").Trim().TrimStart('.').ToLowerInvariant();
        return fmt switch { "mp3" => ".mp3", "m4a" => ".m4a", "aac" => ".aac", "ogg" => ".ogg", "opus" => ".ogg", "flac" => ".flac", "webm" => ".webm", "wav" => ".wav", _ => ".m4a" };
    }
}

internal sealed class EchoPlaylistDownloadManager : IDisposable
{
    private readonly string _profilePath;
    private readonly HttpClient _http;
    private readonly bool _ownsHttp;
    private readonly SemaphoreSlim _workerSlots;
    private readonly Lock _gate = new();
    private readonly Lock _m3uGate = new();
    private readonly List<EchoDownloadJob> _jobs = [];
    private readonly Dictionary<string, CancellationTokenSource> _activeCts = new(StringComparer.OrdinalIgnoreCase);
    private bool _disposed;
    private bool _offlineMode;

    /// <summary>Default download destination: the user's Downloads folder,
    /// files saved directly there as single files (owner-directed parity
    /// with the Android "Download folder as usual" expectation). Jobs from
    /// older builds keep their journaled playlist-subfolder paths.</summary>
    internal static string DefaultDownloadsRoot
    {
        get
        {
            var profile = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            if (!string.IsNullOrWhiteSpace(profile))
                return Path.Combine(profile, "Downloads");
            return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyMusic), "Makaw Downloads");
        }
    }

    internal event Action<EchoDownloadJob>? JobChanged;
    internal event Action<string, string, string, IReadOnlyList<string>>? PlaylistCompletedOrUpdated;

    internal EchoPlaylistDownloadManager(string profilePath, int maxConcurrency = 2, HttpMessageHandler? handler = null)
    {
        _profilePath = profilePath;
        _workerSlots = new SemaphoreSlim(Math.Clamp(maxConcurrency, 1, 3));
        if (handler is not null)
        {
            _http = new HttpClient(handler, disposeHandler: false) { Timeout = TimeSpan.FromMinutes(10) };
            _ownsHttp = true;
        }
        else
        {
            var sockHandler = new SocketsHttpHandler { AutomaticDecompression = DecompressionMethods.None };
            _http = new HttpClient(sockHandler, disposeHandler: true) { Timeout = TimeSpan.FromMinutes(10) };
            _ownsHttp = true;
        }
        _http.DefaultRequestHeaders.UserAgent.ParseAdd("Makaw-EchoDiscover/3.15.0");
        LoadQueueJournal();
    }

    internal void SetOfflineMode(bool offline) => _offlineMode = offline;

    internal IReadOnlyList<EchoDownloadJob> SnapshotJobs()
    {
        lock (_gate) return _jobs.ToArray();
    }

    internal static string LoadDownloadsRoot(string profilePath)
    {
        if (!string.IsNullOrWhiteSpace(profilePath))
        {
            try
            {
                var path = Path.Combine(profilePath, "echo-downloads-folder.txt");
                if (File.Exists(path))
                {
                    var saved = File.ReadAllText(path).Trim();
                    if (!string.IsNullOrWhiteSpace(saved) && Directory.Exists(saved)) return saved;
                }
            }
            catch { }
        }
        return DefaultDownloadsRoot;
    }

    internal static void SaveDownloadsRoot(string profilePath, string folder)
    {
        if (string.IsNullOrWhiteSpace(profilePath) || string.IsNullOrWhiteSpace(folder)) return;
        try
        {
            Directory.CreateDirectory(profilePath);
            File.WriteAllText(Path.Combine(profilePath, "echo-downloads-folder.txt"), folder.Trim());
        }
        catch { }
    }

    internal IReadOnlySet<string> CompletedTrackIds()
    {
        lock (_gate)
        {
            return _jobs
                .Where(j => j.Status is EchoDownloadJobStatus.Completed or EchoDownloadJobStatus.SkippedExisting &&
                            !string.IsNullOrWhiteSpace(j.DestinationPath) &&
                            File.Exists(j.DestinationPath))
                .Select(j => j.Track.Id)
                .ToHashSet(StringComparer.OrdinalIgnoreCase);
        }
    }

    internal IReadOnlyList<string> CompletedAudioFiles()
    {
        lock (_gate)
        {
            return _jobs
                .Where(j => !j.IsVideo &&
                            j.Status is EchoDownloadJobStatus.Completed or EchoDownloadJobStatus.SkippedExisting &&
                            !string.IsNullOrWhiteSpace(j.DestinationPath) &&
                            File.Exists(j.DestinationPath))
                .Select(j => j.DestinationPath)
                .Distinct(StringComparer.OrdinalIgnoreCase)
                .ToArray();
        }
    }

    internal IReadOnlyList<string> CompletedVideoFiles()
    {
        lock (_gate)
        {
            return _jobs
                .Where(j => j.IsVideo &&
                            j.Status is EchoDownloadJobStatus.Completed or EchoDownloadJobStatus.SkippedExisting &&
                            !string.IsNullOrWhiteSpace(j.DestinationPath) &&
                            File.Exists(j.DestinationPath))
                .Select(j => j.DestinationPath)
                .Distinct(StringComparer.OrdinalIgnoreCase)
                .ToArray();
        }
    }

    internal int SyncDeletedPaths(IEnumerable<string> deletedPaths)
    {
        var set = new HashSet<string>(deletedPaths.Where(p => !string.IsNullOrWhiteSpace(p)), StringComparer.OrdinalIgnoreCase);
        if (set.Count == 0) return 0;
        List<EchoDownloadJob> removed = [];
        lock (_gate)
        {
            for (var i = _jobs.Count - 1; i >= 0; i--)
            {
                var job = _jobs[i];
                if (!string.IsNullOrWhiteSpace(job.DestinationPath) && set.Contains(job.DestinationPath))
                {
                    removed.Add(job);
                    _jobs.RemoveAt(i);
                }
            }
            if (removed.Count > 0) SaveQueueJournalLocked();
        }
        foreach (var job in removed) JobChanged?.Invoke(job);
        return removed.Count;
    }

    /// <summary>Normalized artist|title → saved file path for completed or
    /// skipped-existing jobs (Android _markDownloaded parity).</summary>
    internal IReadOnlyDictionary<string, string> CompletedDownloadsByKey()
    {
        var result = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        lock (_gate)
        {
            foreach (var j in _jobs)
            {
                if (j.Status is not (EchoDownloadJobStatus.Completed or EchoDownloadJobStatus.SkippedExisting)) continue;
                if (string.IsNullOrWhiteSpace(j.DestinationPath) || !File.Exists(j.DestinationPath)) continue;
                var key = EchoLibraryResolver.NormalizeMatchKey(j.Track.Artist, j.Track.Title);
                if (!result.ContainsKey(key)) result[key] = j.DestinationPath;
            }
        }
        return result;
    }

    /// <summary>Optional library lookup used for SkipExisting: given a
    /// catalog track, return an existing local Echo library file path.
    /// Wired by MainWindow to the scanned music collection (Android
    /// existingDownloadResolver parity).</summary>
    internal Func<EchoCatalogTrack, string?>? ExistingInLibraryResolver { get; set; }

    internal (bool Enqueued, string Message, EchoDownloadJob? Job) EnqueueTrack(
        EchoCuratedPlaylist playlist,
        EchoCatalogTrack track,
        int trackIndex,
        string? rootFolder,
        int bitrateKbps = 192,
        bool skipExisting = true)
    {
        var preset = EchoDownloadFormatOption.Presets.FirstOrDefault(f => !f.IsVideo && f.BitrateKbps == bitrateKbps)
            ?? new EchoDownloadFormatOption($"mp3-{bitrateKbps}", "Music", $"Classic MP3 ({bitrateKbps}K)", "", false, bitrateKbps, 0, ".mp3");
        return EnqueueTrackWithFormat(playlist, track, trackIndex, rootFolder, preset, skipExisting);
    }

    internal (bool Enqueued, string Message, EchoDownloadJob? Job) EnqueueTrackWithFormat(
        EchoCuratedPlaylist playlist,
        EchoCatalogTrack track,
        int trackIndex,
        string? rootFolder,
        EchoDownloadFormatOption format,
        bool skipExisting = true)
    {
        var needsYtDlp = format.IsVideo ||
                         track.Availability == EchoTrackAvailability.YouTubeExtractable ||
                         string.IsNullOrWhiteSpace(track.DownloadUrl);
        if (!needsYtDlp && !track.CanDownloadMp3)
            return (false, "Track is chart/preview-only (install Media Engine or connect a Free MP3 / self-hosted source).", null);
        if (needsYtDlp && !track.HasExtractionSource && string.IsNullOrWhiteSpace(track.DownloadUrl))
            return (false, "No downloadable source found for this track.", null);

        var targetRoot = string.IsNullOrWhiteSpace(rootFolder) ? DefaultDownloadsRoot : rootFolder.Trim();
        // Flat single-file layout (owner-directed): files land directly in
        // the chosen downloads folder as "Artist - Title.ext" singles —
        // no playlist subfolder and no index prefix. The .m3u8 manifest and
        // Echo playlist registration still group them by playlist.
        var destDir = targetRoot;
        var ext = format.Extension.StartsWith('.') ? format.Extension : "." + format.Extension;
        var fileName = BuildTrackFileName(trackIndex, track, ext);
        if (FileExclusionFilter.ShouldExclude(fileName) || !BrowserDownloadName.IsAllowed(fileName))
            return (false, "Target filename rejected by security filter.", null);

        var destPath = Path.Combine(destDir, fileName);
        lock (_gate)
        {
            var existing = _jobs.FirstOrDefault(j =>
                string.Equals(j.DestinationPath, destPath, StringComparison.OrdinalIgnoreCase) &&
                j.Status is EchoDownloadJobStatus.Queued or EchoDownloadJobStatus.Downloading or EchoDownloadJobStatus.Transcoding or EchoDownloadJobStatus.Tagging);
            if (existing is not null)
                return (false, $"{track.Title} is already queued.", existing);
        }

        // SkipExisting parity (Android _findExistingDownload): exact target
        // file, same-song file already in the playlist folder (any index),
        // or a copy already present in the Echo library.
        string? existingFoundPath = null;
        if (skipExisting && File.Exists(destPath) && new FileInfo(destPath).Length > 0)
            existingFoundPath = destPath;
        else if (skipExisting)
            existingFoundPath = FindExistingInFolder(destDir, track);
        if (existingFoundPath is null && skipExisting)
        {
            try
            {
                var fromLibrary = ExistingInLibraryResolver?.Invoke(track);
                if (!string.IsNullOrWhiteSpace(fromLibrary) && File.Exists(fromLibrary))
                    existingFoundPath = fromLibrary;
            }
            catch { }
        }

        if (skipExisting && existingFoundPath is not null)
        {
            var existingLength = new FileInfo(existingFoundPath).Length;
            var skippedJob = new EchoDownloadJob
            {
                PlaylistId = playlist.Id,
                PlaylistTitle = playlist.Title,
                TrackIndex = trackIndex,
                Track = track with { IsDownloaded = true, ResolvedLocalPath = existingFoundPath },
                DestinationFolder = destDir,
                DestinationPath = existingFoundPath,
                TargetBitrateKbps = format.BitrateKbps,
                IsVideo = format.IsVideo,
                MaxVideoHeight = format.MaxVideoHeight,
                TargetExtension = ext,
                Status = EchoDownloadJobStatus.SkippedExisting,
                TotalBytes = existingLength,
                BytesReceived = existingLength,
                Notice = "Already downloaded (skipped)",
                CompletedUtc = DateTimeOffset.UtcNow,
            };
            lock (_gate) { _jobs.Add(skippedJob); SaveQueueJournalLocked(); }
            JobChanged?.Invoke(skippedJob);
            if (!format.IsVideo) UpdateM3uAndNotifyPlaylist(playlist.Id, playlist.Title, destDir);
            return (true, $"Skipped existing: {Path.GetFileName(existingFoundPath)}", skippedJob);
        }

        var job = new EchoDownloadJob
        {
            PlaylistId = playlist.Id,
            PlaylistTitle = playlist.Title,
            TrackIndex = trackIndex,
            Track = track,
            DestinationFolder = destDir,
            DestinationPath = destPath,
            TargetBitrateKbps = format.BitrateKbps,
            IsVideo = format.IsVideo,
            MaxVideoHeight = format.MaxVideoHeight,
            TargetExtension = ext,
            Status = EchoDownloadJobStatus.Queued,
        };
        lock (_gate) { _jobs.Add(job); SaveQueueJournalLocked(); }
        JobChanged?.Invoke(job);
        _ = RunJobAsync(job);
        return (true, $"Queued {track.Title} ({format.Title})", job);
    }

    internal (int Enqueued, int SkippedNonDownloadable, int AlreadyQueued) EnqueuePlaylist(
        EchoCuratedPlaylist playlist,
        string? rootFolder,
        int bitrateKbps = 192,
        bool skipExisting = true)
    {
        var enqueued = 0;
        var nonDownloadable = 0;
        var alreadyQueued = 0;
        for (var i = 0; i < playlist.Tracks.Count; i++)
        {
            var tr = playlist.Tracks[i];
            if (!tr.CanDownloadMp3)
            {
                nonDownloadable++;
                continue;
            }
            var (ok, msg, _) = EnqueueTrack(playlist, tr, i + 1, rootFolder, bitrateKbps, skipExisting);
            if (ok) enqueued++;
            else if (msg.Contains("already queued", StringComparison.OrdinalIgnoreCase)) alreadyQueued++;
            else nonDownloadable++;
        }
        return (enqueued, nonDownloadable, alreadyQueued);
    }

    internal void PauseAll()
    {
        List<EchoDownloadJob> paused = [];
        lock (_gate)
        {
            foreach (var job in _jobs)
            {
                if (job.Status is EchoDownloadJobStatus.Queued or EchoDownloadJobStatus.Downloading or EchoDownloadJobStatus.Transcoding or EchoDownloadJobStatus.Tagging)
                {
                    job.Status = EchoDownloadJobStatus.Paused;
                    job.Notice = "Paused by user";
                    paused.Add(job);
                    if (_activeCts.TryGetValue(job.JobId, out var cts))
                    {
                        try { cts.Cancel(); } catch { }
                    }
                }
            }
            SaveQueueJournalLocked();
        }
        foreach (var j in paused) JobChanged?.Invoke(j);
    }

    internal void ResumeAll()
    {
        List<EchoDownloadJob> toResume = [];
        lock (_gate)
        {
            foreach (var job in _jobs)
            {
                if (job.Status == EchoDownloadJobStatus.Paused)
                {
                    job.Status = EchoDownloadJobStatus.Queued;
                    job.Notice = "Resuming…";
                    toResume.Add(job);
                }
            }
            SaveQueueJournalLocked();
        }
        foreach (var j in toResume)
        {
            JobChanged?.Invoke(j);
            _ = RunJobAsync(j);
        }
    }

    internal void RetryFailed()
    {
        List<EchoDownloadJob> toRetry = [];
        lock (_gate)
        {
            foreach (var job in _jobs)
            {
                if (job.Status == EchoDownloadJobStatus.Failed)
                {
                    job.Status = EchoDownloadJobStatus.Queued;
                    job.ErrorMessage = null;
                    job.Notice = "Retrying…";
                    toRetry.Add(job);
                }
            }
            SaveQueueJournalLocked();
        }
        foreach (var j in toRetry)
        {
            JobChanged?.Invoke(j);
            _ = RunJobAsync(j);
        }
    }

    internal void CancelJob(string jobId)
    {
        EchoDownloadJob? target;
        lock (_gate)
        {
            target = _jobs.FirstOrDefault(j => string.Equals(j.JobId, jobId, StringComparison.OrdinalIgnoreCase));
            if (target is null) return;
            target.Status = EchoDownloadJobStatus.Cancelled;
            target.Notice = "Cancelled";
            if (_activeCts.TryGetValue(jobId, out var cts))
            {
                try { cts.Cancel(); } catch { }
            }
            SaveQueueJournalLocked();
        }
        JobChanged?.Invoke(target);
    }

    /// <summary>Pauses a single queued/downloading job (Android pauseTrack).</summary>
    internal void PauseJob(string jobId)
    {
        EchoDownloadJob? target = null;
        lock (_gate)
        {
            target = _jobs.FirstOrDefault(j => string.Equals(j.JobId, jobId, StringComparison.OrdinalIgnoreCase));
            if (target is null) return;
            if (target.Status is EchoDownloadJobStatus.Queued or EchoDownloadJobStatus.Downloading or EchoDownloadJobStatus.Transcoding or EchoDownloadJobStatus.Tagging)
            {
                target.Status = EchoDownloadJobStatus.Paused;
                target.Notice = "Paused by user";
                if (_activeCts.TryGetValue(jobId, out var cts))
                {
                    try { cts.Cancel(); } catch { }
                }
            }
            SaveQueueJournalLocked();
        }
        if (target is not null) JobChanged?.Invoke(target);
    }

    /// <summary>Resumes a single paused job (Android resumeTrack).</summary>
    internal void ResumeJob(string jobId)
    {
        EchoDownloadJob? target = null;
        lock (_gate)
        {
            target = _jobs.FirstOrDefault(j => string.Equals(j.JobId, jobId, StringComparison.OrdinalIgnoreCase));
            if (target is null || target.Status != EchoDownloadJobStatus.Paused) return;
            target.Status = EchoDownloadJobStatus.Queued;
            target.Notice = "Resuming…";
            SaveQueueJournalLocked();
        }
        JobChanged?.Invoke(target);
        _ = RunJobAsync(target);
    }

    /// <summary>Retries a single failed/cancelled job (Android retryTrack).</summary>
    internal void RetryJob(string jobId)
    {
        EchoDownloadJob? target = null;
        lock (_gate)
        {
            target = _jobs.FirstOrDefault(j => string.Equals(j.JobId, jobId, StringComparison.OrdinalIgnoreCase));
            if (target is null || target.Status is not (EchoDownloadJobStatus.Failed or EchoDownloadJobStatus.Cancelled)) return;
            target.Status = EchoDownloadJobStatus.Queued;
            target.ErrorMessage = null;
            target.Notice = "Retrying…";
            SaveQueueJournalLocked();
        }
        JobChanged?.Invoke(target);
        _ = RunJobAsync(target);
    }

    /// <summary>Removes a job and any .part leftovers (Android removeTrack).</summary>
    internal bool RemoveJob(string jobId)
    {
        EchoDownloadJob? target = null;
        lock (_gate)
        {
            target = _jobs.FirstOrDefault(j => string.Equals(j.JobId, jobId, StringComparison.OrdinalIgnoreCase));
            if (target is null) return false;
            if (_activeCts.TryGetValue(jobId, out var cts))
            {
                try { cts.Cancel(); } catch { }
            }
            _jobs.Remove(target);
            SaveQueueJournalLocked();
        }
        try
        {
            if (!string.IsNullOrWhiteSpace(target.DestinationPath) && File.Exists(target.DestinationPath + ".part"))
                File.Delete(target.DestinationPath + ".part");
            if (!string.IsNullOrWhiteSpace(target.DestinationFolder))
                CleanupTempFiles(target.DestinationFolder, $".{target.JobId}.tmp.*");
            CleanupDirectoryQuietly(CreateJobStagingDir(target.JobId, create: false));
        }
        catch { }
        JobChanged?.Invoke(target);
        return true;
    }

    internal void ClearCompleted()
    {
        lock (_gate)
        {
            _jobs.RemoveAll(j => j.Status is EchoDownloadJobStatus.Completed or EchoDownloadJobStatus.SkippedExisting or EchoDownloadJobStatus.Cancelled);
            SaveQueueJournalLocked();
        }
    }

    internal void ResumePendingFromJournal()
    {
        List<EchoDownloadJob> queued;
        lock (_gate)
        {
            queued = _jobs.Where(j => j.Status == EchoDownloadJobStatus.Queued).ToList();
        }
        foreach (var j in queued) _ = RunJobAsync(j);
    }

    private async Task RunJobAsync(EchoDownloadJob job)
    {
        if (_disposed) return;
        CancellationTokenSource cts;
        lock (_gate)
        {
            if (job.Status is EchoDownloadJobStatus.Paused or EchoDownloadJobStatus.Cancelled or EchoDownloadJobStatus.Completed)
                return;
            cts = new CancellationTokenSource();
            _activeCts[job.JobId] = cts;
        }

        var slotTaken = false;
        string? stagingDir = null;
        try
        {
            await _workerSlots.WaitAsync(cts.Token);
            slotTaken = true;
            if (_disposed || job.Status is EchoDownloadJobStatus.Paused or EchoDownloadJobStatus.Cancelled)
                return;

            Directory.CreateDirectory(job.DestinationFolder);
            if (FileExclusionFilter.ShouldExclude(job.DestinationPath))
                throw new InvalidOperationException("Destination excluded by FileExclusionFilter.");

            stagingDir = CreateJobStagingDir(job.JobId, create: true);

            job.Status = EchoDownloadJobStatus.Downloading;
            job.ErrorMessage = null;
            job.Notice = null;
            SaveJobUpdate(job);

            var finalPath = job.DestinationPath;
            string stagedFinal;
            var useYtDlp = job.IsVideo ||
                           job.Track.Availability == EchoTrackAvailability.YouTubeExtractable ||
                           string.IsNullOrWhiteSpace(job.Track.DownloadUrl);

            if (useYtDlp && (job.Track.HasExtractionSource || string.IsNullOrWhiteSpace(job.Track.DownloadUrl)))
            {
                var (ok, producedStaged, err) = await DownloadViaYtDlpAsync(job, stagingDir, cts.Token);
                if (!ok || string.IsNullOrEmpty(producedStaged) || !File.Exists(producedStaged))
                    throw new InvalidOperationException(err ?? "Media engine extraction failed.");
                stagedFinal = producedStaged;
                finalPath = job.DestinationPath;
            }
            else
            {
                var partPath = Path.Combine(stagingDir, "download.part");
                var existingPartBytes = File.Exists(partPath) ? new FileInfo(partPath).Length : 0;

                using var req = new HttpRequestMessage(HttpMethod.Get, job.Track.DownloadUrl);
                if (existingPartBytes > 0)
                {
                    req.Headers.Range = new RangeHeaderValue(existingPartBytes, null);
                    if (!string.IsNullOrWhiteSpace(job.ETag) && EntityTagHeaderValue.TryParse(job.ETag, out var etag))
                        req.Headers.IfRange = new RangeConditionHeaderValue(etag);
                }

                using var resp = await _http.SendAsync(req, HttpCompletionOption.ResponseHeadersRead, cts.Token);
                if (resp.StatusCode == HttpStatusCode.RequestedRangeNotSatisfiable && existingPartBytes > 0)
                {
                    // Server already has full file or rejects range -> verify or restart cleanly.
                    File.Delete(partPath);
                    existingPartBytes = 0;
                    using var retryReq = new HttpRequestMessage(HttpMethod.Get, job.Track.DownloadUrl);
                    using var retryResp = await _http.SendAsync(retryReq, HttpCompletionOption.ResponseHeadersRead, cts.Token);
                    retryResp.EnsureSuccessStatusCode();
                    await StreamResponseToPartAsync(retryResp, partPath, append: false, job, cts.Token);
                }
                else
                {
                    resp.EnsureSuccessStatusCode();
                    var append = resp.StatusCode == HttpStatusCode.PartialContent && existingPartBytes > 0;
                    await StreamResponseToPartAsync(resp, partPath, append, job, cts.Token);
                }

                if (job.IsVideo)
                {
                    var ffmpeg = MediaSnifferService.FindFfmpegPath();
                    if (string.IsNullOrEmpty(ffmpeg) || !File.Exists(ffmpeg))
                        throw new InvalidOperationException("FFmpeg is required to verify & save a playable MP4 with audio.");
                    job.Status = EchoDownloadJobStatus.Transcoding;
                    SaveJobUpdate(job);
                    var stagedMp4 = Path.Combine(stagingDir, "final.mp4");
                    var (mp4Ok, mp4Err) = await EnsurePlayableMp4WithAudioAsync(ffmpeg, partPath, stagedMp4, cts.Token);
                    if (!mp4Ok) throw new InvalidOperationException(mp4Err ?? "Could not create a playable MP4 with audio.");
                    finalPath = Path.ChangeExtension(job.DestinationPath, ".mp4");
                    job.DestinationPath = finalPath;
                    stagedFinal = stagedMp4;
                }
                else
                {
                    var isMp3 = DetectIsMp3(partPath, job.Track.SourceFormat, job.Track.DownloadUrl);
                    if (isMp3 && string.Equals(job.TargetExtension, ".mp3", StringComparison.OrdinalIgnoreCase))
                    {
                        stagedFinal = Path.Combine(stagingDir, "final.mp3");
                        File.Move(partPath, stagedFinal, overwrite: true);
                    }
                    else
                    {
                        var ffmpeg = MediaSnifferService.FindFfmpegPath();
                        if (!string.IsNullOrEmpty(ffmpeg) && File.Exists(ffmpeg) && string.Equals(job.TargetExtension, ".mp3", StringComparison.OrdinalIgnoreCase))
                        {
                            job.Status = EchoDownloadJobStatus.Transcoding;
                            SaveJobUpdate(job);
                            var tmpMp3 = Path.Combine(stagingDir, "final.mp3");
                            var ok = await TranscodeWithFfmpegAsync(ffmpeg, partPath, tmpMp3, job.TargetBitrateKbps, cts.Token);
                            if (ok && File.Exists(tmpMp3) && new FileInfo(tmpMp3).Length > 0)
                            {
                                stagedFinal = tmpMp3;
                            }
                            else
                            {
                                try { if (File.Exists(tmpMp3)) File.Delete(tmpMp3); } catch { }
                                var nativeExt = EchoAudioSniffer.NativeExtensionFor(partPath, job.Track.SourceFormat);
                                finalPath = Path.ChangeExtension(job.DestinationPath, nativeExt);
                                job.DestinationPath = finalPath;
                                job.Notice = "Saved native format (FFmpeg transcode did not complete)";
                                stagedFinal = Path.Combine(stagingDir, "final" + nativeExt);
                                File.Move(partPath, stagedFinal, overwrite: true);
                            }
                        }
                        else
                        {
                            var nativeExt = EchoAudioSniffer.NativeExtensionFor(partPath, job.Track.SourceFormat);
                            finalPath = Path.ChangeExtension(job.DestinationPath, nativeExt);
                            job.DestinationPath = finalPath;
                            job.Notice = "Saved native format (install ffmpeg.exe for MP3 transcoding)";
                            stagedFinal = Path.Combine(stagingDir, "final" + nativeExt);
                            File.Move(partPath, stagedFinal, overwrite: true);
                        }
                    }
                }
            }

            if (!job.IsVideo && finalPath.EndsWith(".mp3", StringComparison.OrdinalIgnoreCase))
            {
                job.Status = EchoDownloadJobStatus.Tagging;
                SaveJobUpdate(job);
                var coverBytes = await TryDownloadCoverArtAsync(job.Track.CoverArtUrl, cts.Token);
                var tagEdit = new AudioTagEdit(
                    job.Track.Title,
                    job.Track.Artist,
                    string.IsNullOrWhiteSpace(job.Track.Album) ? job.PlaylistTitle : job.Track.Album,
                    job.Track.Genre,
                    (uint)Math.Max(0, job.Track.Year));
                AudioTagEditor.WriteId3v23TagsAndArt(stagedFinal, tagEdit, coverBytes, job.TrackIndex);
            }

            // Publish ONLY the single clean, finished .mp3 / .mp4 file into the Downloads folder.
            File.Move(stagedFinal, finalPath, overwrite: true);

            if (!job.IsVideo)
            {
                await TryFetchLrclibAsync(finalPath, job.Track, cts.Token);
            }

            job.TotalBytes = File.Exists(finalPath) ? new FileInfo(finalPath).Length : job.TotalBytes;
            job.BytesReceived = job.TotalBytes;
            job.Status = EchoDownloadJobStatus.Completed;
            job.CompletedUtc = DateTimeOffset.UtcNow;
            if (string.IsNullOrWhiteSpace(job.Notice))
                job.Notice = job.IsVideo
                    ? $"Saved {job.MaxVideoHeight}p MP4 (with audio)"
                    : (finalPath.EndsWith(".mp3", StringComparison.OrdinalIgnoreCase)
                        ? $"Saved · ID3v2.3 tagged ({job.TargetBitrateKbps} kbps)"
                        : "Saved native M4A audio");
            SaveJobUpdate(job);
            if (!job.IsVideo)
                UpdateM3uAndNotifyPlaylist(job.PlaylistId, job.PlaylistTitle, job.DestinationFolder);
        }
        catch (OperationCanceledException)
        {
            if (job.Status is not EchoDownloadJobStatus.Paused and not EchoDownloadJobStatus.Cancelled)
            {
                job.Status = EchoDownloadJobStatus.Paused;
                job.Notice = "Paused";
            }
            SaveJobUpdate(job);
        }
        catch (Exception ex)
        {
            job.Status = EchoDownloadJobStatus.Failed;
            job.ErrorMessage = ex.Message;
            SaveJobUpdate(job);
        }
        finally
        {
            lock (_gate)
            {
                if (_activeCts.Remove(job.JobId, out var removed))
                    removed.Dispose();
            }
            if (stagingDir is not null && job.Status != EchoDownloadJobStatus.Paused)
                CleanupDirectoryQuietly(stagingDir);
            if (slotTaken) _workerSlots.Release();
        }
    }

    private async Task StreamResponseToPartAsync(
        HttpResponseMessage resp,
        string partPath,
        bool append,
        EchoDownloadJob job,
        CancellationToken ct)
    {
        if (resp.Headers.ETag is { } etag) job.ETag = etag.ToString();
        var contentLen = resp.Content.Headers.ContentLength;
        var baseOffset = append && File.Exists(partPath) ? new FileInfo(partPath).Length : 0;
        job.BytesReceived = baseOffset;
        if (contentLen.HasValue) job.TotalBytes = baseOffset + contentLen.Value;
        SaveJobUpdate(job);

        await using var src = await resp.Content.ReadAsStreamAsync(ct);
        await using var dst = new FileStream(partPath, append ? FileMode.Append : FileMode.Create, FileAccess.Write, FileShare.None);
        var buf = new byte[32768];
        var lastNotify = Environment.TickCount64;
        while (true)
        {
            var read = await src.ReadAsync(buf.AsMemory(0, buf.Length), ct);
            if (read <= 0) break;
            await dst.WriteAsync(buf.AsMemory(0, read), ct);
            job.BytesReceived += read;
            if (Environment.TickCount64 - lastNotify >= 220)
            {
                lastNotify = Environment.TickCount64;
                JobChanged?.Invoke(job);
            }
        }
        await dst.FlushAsync(ct);
        if (job.TotalBytes <= 0) job.TotalBytes = job.BytesReceived;
    }

    private async Task<byte[]?> TryDownloadCoverArtAsync(string? coverUrl, CancellationToken ct)
    {
        if (string.IsNullOrWhiteSpace(coverUrl) || !Uri.TryCreate(coverUrl, UriKind.Absolute, out var uri) ||
            uri.Scheme is not ("http" or "https"))
            return null;
        try
        {
            using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct);
            linked.CancelAfter(TimeSpan.FromSeconds(6));
            using var resp = await _http.GetAsync(uri, linked.Token);
            if (!resp.IsSuccessStatusCode) return null;
            var bytes = await resp.Content.ReadAsByteArrayAsync(linked.Token);
            return bytes.Length is > 0 and <= 2 * 1024 * 1024 ? bytes : null;
        }
        catch { return null; }
    }

    private string CreateJobStagingDir(string jobId, bool create)
    {
        var baseDir = string.IsNullOrWhiteSpace(_profilePath)
            ? Path.Combine(Path.GetTempPath(), "makaw-dl-staging")
            : Path.Combine(_profilePath, "dl-staging");
        var dir = Path.Combine(baseDir, SanitizeSegment(jobId, "job"));
        if (create) Directory.CreateDirectory(dir);
        return dir;
    }

    private static void CleanupDirectoryQuietly(string dir)
    {
        try
        {
            if (!string.IsNullOrWhiteSpace(dir) && Directory.Exists(dir))
                Directory.Delete(dir, recursive: true);
        }
        catch { }
    }

    private async Task TryFetchLrclibAsync(string audioPath, EchoCatalogTrack track, CancellationToken ct)
    {
        if (_offlineMode || string.IsNullOrWhiteSpace(_profilePath) ||
            string.IsNullOrWhiteSpace(track.Artist) || string.IsNullOrWhiteSpace(track.Title))
            return;
        // Skip live LRCLIB HTTP calls for loopback QA/self-hosted test URLs so offline tests stay hermetic.
        if (Uri.TryCreate(track.DownloadUrl, UriKind.Absolute, out var dlUri) && dlUri.IsLoopback)
            return;
        try
        {
            // Save cached .lrc inside Makaw's profile directory (never cluttering Downloads).
            var lyricsDir = Path.Combine(_profilePath, "lyrics-cache");
            var lrcPath = Path.Combine(lyricsDir, Path.GetFileNameWithoutExtension(audioPath) + ".lrc");
            if (File.Exists(lrcPath) || FileExclusionFilter.ShouldExclude(lrcPath)) return;
            // Try cleaned lyric-search candidates (feat-stripped, bare-title,
            // split "Artist - Song") until LRCLIB returns synced lyrics.
            foreach (var (candTitle, candArtist) in SongTitleCleaner.LyricsCandidates(track.Title, track.Artist))
            {
                using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct);
                linked.CancelAfter(TimeSpan.FromSeconds(4));
                var url = $"https://lrclib.net/api/get?artist_name={Uri.EscapeDataString(candArtist)}&track_name={Uri.EscapeDataString(candTitle)}";
                using var resp = await _http.GetAsync(url, linked.Token);
                if (!resp.IsSuccessStatusCode) continue;
                using var stream = await resp.Content.ReadAsStreamAsync(linked.Token);
                using var doc = await JsonDocument.ParseAsync(stream, cancellationToken: linked.Token);
                var synced = doc.RootElement.TryGetProperty("syncedLyrics", out var sEl) ? sEl.GetString() : null;
                if (!string.IsNullOrWhiteSpace(synced))
                {
                    Directory.CreateDirectory(lyricsDir);
                    File.WriteAllText(lrcPath, synced, new UTF8Encoding(false));
                    return;
                }
            }
        }
        catch { }
    }

    private async Task<(bool Ok, string? StagedPath, string? Error)> DownloadViaYtDlpAsync(
        EchoDownloadJob job,
        string stagingDir,
        CancellationToken ct)
    {
        var ytDlp = MediaEngineLocator.FindYtDlpPath();
        if (string.IsNullOrEmpty(ytDlp))
            return (false, null, "Install Media Engine (yt-dlp) from Discover toolbar to download YouTube tracks.");

        var ffmpeg = MediaSnifferService.FindFfmpegPath();
        if ((job.TargetExtension == ".mp3" || job.IsVideo) && string.IsNullOrEmpty(ffmpeg))
            return (false, null, "FFmpeg was not found for MP3/MP4 muxing (or choose Fast M4A format).");

        var targetUrl = !string.IsNullOrWhiteSpace(job.Track.VideoId)
            ? $"https://www.youtube.com/watch?v={job.Track.VideoId}"
            : (!string.IsNullOrWhiteSpace(job.Track.PageUrl)
                ? job.Track.PageUrl
                : $"ytsearch1:{job.Track.SearchQueryFallback ?? $"{job.Track.Artist} {job.Track.Title} official music video"}");

        Directory.CreateDirectory(stagingDir);
        var stemTmp = Path.Combine(stagingDir, "media");
        var psi = new ProcessStartInfo(ytDlp)
        {
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
        };
        psi.ArgumentList.Add("--no-playlist");
        psi.ArgumentList.Add("--no-warnings");
        psi.ArgumentList.Add("--no-write-subs");
        psi.ArgumentList.Add("--no-write-thumbnail");
        psi.ArgumentList.Add("--no-write-info-json");
        psi.ArgumentList.Add("--no-write-description");
        psi.ArgumentList.Add("--no-write-comments");
        psi.ArgumentList.Add("--no-keep-fragments");
        psi.ArgumentList.Add("--newline");
        psi.ArgumentList.Add("--progress");
        if (!string.IsNullOrEmpty(ffmpeg) && Path.GetDirectoryName(ffmpeg) is { } ffDir)
        {
            psi.ArgumentList.Add("--ffmpeg-location");
            psi.ArgumentList.Add(ffDir);
        }

        if (job.IsVideo)
        {
            var h = job.MaxVideoHeight > 0 ? job.MaxVideoHeight : 720;
            psi.ArgumentList.Add("-f");
            psi.ArgumentList.Add($"bestvideo[height<={h}][vcodec^=avc1][ext=mp4]+bestaudio[acodec^=mp4a][ext=m4a]/bestvideo[height<={h}][ext=mp4]+bestaudio[ext=m4a]/bestvideo[height<={h}]+bestaudio/best[height<={h}]");
            psi.ArgumentList.Add("--merge-output-format");
            psi.ArgumentList.Add("mp4");
            psi.ArgumentList.Add("--remux-video");
            psi.ArgumentList.Add("mp4");
        }
        else if (string.Equals(job.TargetExtension, ".m4a", StringComparison.OrdinalIgnoreCase))
        {
            psi.ArgumentList.Add("-f");
            psi.ArgumentList.Add("bestaudio[ext=m4a]/bestaudio");
        }
        else
        {
            psi.ArgumentList.Add("-f");
            psi.ArgumentList.Add("bestaudio/best");
            psi.ArgumentList.Add("--extract-audio");
            psi.ArgumentList.Add("--audio-format");
            psi.ArgumentList.Add("mp3");
            psi.ArgumentList.Add("--audio-quality");
            psi.ArgumentList.Add($"{job.TargetBitrateKbps}K");
        }
        psi.ArgumentList.Add("-o");
        psi.ArgumentList.Add($"{stemTmp}.%(ext)s");
        psi.ArgumentList.Add(targetUrl);

        try
        {
            using var proc = Process.Start(psi);
            if (proc is null) return (false, null, "Could not start yt-dlp process.");
            using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct);
            linked.CancelAfter(TimeSpan.FromMinutes(3));
            using var reg = linked.Token.Register(() => { try { proc.Kill(entireProcessTree: true); } catch { } });

            var lastErr = "";
            var outTask = Task.Run(async () =>
            {
                while (await proc.StandardOutput.ReadLineAsync() is { } line)
                {
                    var m = Regex.Match(line, @"(\d+(?:\.\d+)?)%");
                    if (m.Success)
                    {
                        job.Notice = line.Contains("ffmpeg", StringComparison.OrdinalIgnoreCase)
                            ? "Converting…"
                            : $"Downloading {m.Groups[1].Value}%";
                        JobChanged?.Invoke(job);
                    }
                    else if (line.Contains("[ExtractAudio]", StringComparison.OrdinalIgnoreCase) ||
                             line.Contains("[Merger]", StringComparison.OrdinalIgnoreCase) ||
                             line.Contains("[VideoRemuxer]", StringComparison.OrdinalIgnoreCase))
                    {
                        job.Status = EchoDownloadJobStatus.Transcoding;
                        SaveJobUpdate(job);
                    }
                }
            }, CancellationToken.None);

            var errTask = Task.Run(async () =>
            {
                while (await proc.StandardError.ReadLineAsync() is { } line)
                {
                    if (!string.IsNullOrWhiteSpace(line)) lastErr = line.Trim();
                }
            }, CancellationToken.None);

            await proc.WaitForExitAsync(linked.Token);
            await Task.WhenAll(outTask, errTask);

            var produced = Directory.EnumerateFiles(stagingDir, "media.*")
                .Where(p => !p.EndsWith(".part", StringComparison.OrdinalIgnoreCase) &&
                            !p.EndsWith(".ytdl", StringComparison.OrdinalIgnoreCase) &&
                            new FileInfo(p).Length > 1024)
                .OrderByDescending(p => string.Equals(Path.GetExtension(p), job.TargetExtension, StringComparison.OrdinalIgnoreCase))
                .ThenByDescending(p => new FileInfo(p).Length)
                .FirstOrDefault();

            if (proc.ExitCode != 0 || string.IsNullOrEmpty(produced) || !File.Exists(produced))
                return (false, null, string.IsNullOrWhiteSpace(lastErr) ? $"yt-dlp exited with code {proc.ExitCode}." : lastErr);

            if (job.IsVideo)
            {
                job.Status = EchoDownloadJobStatus.Transcoding;
                job.Notice = "Verifying audio & finalizing MP4…";
                SaveJobUpdate(job);
                var stagedMp4 = Path.Combine(stagingDir, "final.mp4");
                var (mp4Ok, mp4Err) = await EnsurePlayableMp4WithAudioAsync(ffmpeg!, produced, stagedMp4, ct);
                if (!mp4Ok) return (false, null, mp4Err ?? "Could not mux playable MP4 with audio.");
                job.DestinationPath = Path.ChangeExtension(job.DestinationPath, ".mp4");
                return (true, stagedMp4, null);
            }

            if (string.Equals(job.TargetExtension, ".mp3", StringComparison.OrdinalIgnoreCase))
            {
                if (EchoAudioSniffer.SniffFile(produced) == EchoAudioContainer.Mp3 &&
                    produced.EndsWith(".mp3", StringComparison.OrdinalIgnoreCase))
                {
                    var stagedMp3 = Path.Combine(stagingDir, "final.mp3");
                    File.Move(produced, stagedMp3, overwrite: true);
                    return (true, stagedMp3, null);
                }

                if (!string.IsNullOrEmpty(ffmpeg) && File.Exists(ffmpeg))
                {
                    job.Status = EchoDownloadJobStatus.Transcoding;
                    job.Notice = "Converting to MP3…";
                    SaveJobUpdate(job);
                    var stagedMp3 = Path.Combine(stagingDir, "final.mp3");
                    if (await TranscodeWithFfmpegAsync(ffmpeg, produced, stagedMp3, job.TargetBitrateKbps, ct) &&
                        File.Exists(stagedMp3) && new FileInfo(stagedMp3).Length > 1024)
                    {
                        return (true, stagedMp3, null);
                    }
                }
            }

            var actualExt = EchoAudioSniffer.NativeExtensionFor(produced, job.TargetExtension);
            if (string.IsNullOrEmpty(actualExt)) actualExt = Path.GetExtension(produced).ToLowerInvariant();
            if (!string.Equals(actualExt, job.TargetExtension, StringComparison.OrdinalIgnoreCase))
                job.DestinationPath = Path.ChangeExtension(job.DestinationPath, actualExt);
            var stagedNative = Path.Combine(stagingDir, "final" + actualExt);
            File.Move(produced, stagedNative, overwrite: true);
            return (true, stagedNative, null);
        }
        catch (OperationCanceledException)
        {
            throw;
        }
        catch (Exception ex)
        {
            return (false, null, ex.Message);
        }
    }

    internal static async Task<(bool HasVideo, bool HasAudio, string? VideoCodec, string? AudioCodec)> ProbeMediaStreamsAsync(
        string ffmpegExe,
        string filePath,
        CancellationToken ct)
    {
        try
        {
            var psi = new ProcessStartInfo(ffmpegExe)
            {
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
            };
            psi.ArgumentList.Add("-hide_banner");
            psi.ArgumentList.Add("-i");
            psi.ArgumentList.Add(filePath);

            using var proc = Process.Start(psi);
            if (proc is null) return (false, false, null, null);
            using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct);
            linked.CancelAfter(TimeSpan.FromSeconds(20));
            _ = proc.StandardOutput.ReadToEndAsync(linked.Token);
            var errTask = proc.StandardError.ReadToEndAsync(linked.Token);
            await proc.WaitForExitAsync(linked.Token);
            var err = await errTask;

            var vMatch = Regex.Match(err, @"Stream #\d+:\d+[^\r\n]*?:\s*Video:\s*([^\s(,]+)", RegexOptions.IgnoreCase);
            var aMatch = Regex.Match(err, @"Stream #\d+:\d+[^\r\n]*?:\s*Audio:\s*([^\s(,]+)", RegexOptions.IgnoreCase);
            return (
                vMatch.Success,
                aMatch.Success,
                vMatch.Success ? vMatch.Groups[1].Value.Trim().ToLowerInvariant() : null,
                aMatch.Success ? aMatch.Groups[1].Value.Trim().ToLowerInvariant() : null);
        }
        catch
        {
            return (false, false, null, null);
        }
    }

    internal static async Task<(bool Ok, string? Error)> EnsurePlayableMp4WithAudioAsync(
        string ffmpegExe,
        string inputPath,
        string outputMp4Path,
        CancellationToken ct)
    {
        try
        {
            var (hasVideo, hasAudio, vCodec, aCodec) = await ProbeMediaStreamsAsync(ffmpegExe, inputPath, ct);
            if (!hasVideo) return (false, "Downloaded media contains no video stream.");
            if (!hasAudio) return (false, "Downloaded video contains no audio stream (aborted to avoid silent MP4).");

            var isH264 = vCodec is not null && (vCodec.Contains("h264", StringComparison.OrdinalIgnoreCase) || vCodec.Contains("avc", StringComparison.OrdinalIgnoreCase));
            var isAac = aCodec is not null && aCodec.Contains("aac", StringComparison.OrdinalIgnoreCase);

            var psi = new ProcessStartInfo(ffmpegExe)
            {
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
            };
            psi.ArgumentList.Add("-y");
            psi.ArgumentList.Add("-i");
            psi.ArgumentList.Add(inputPath);
            psi.ArgumentList.Add("-map");
            psi.ArgumentList.Add("0:v:0");
            psi.ArgumentList.Add("-map");
            psi.ArgumentList.Add("0:a:0");

            if (isH264)
            {
                psi.ArgumentList.Add("-c:v");
                psi.ArgumentList.Add("copy");
            }
            else
            {
                psi.ArgumentList.Add("-c:v");
                psi.ArgumentList.Add("libx264");
                psi.ArgumentList.Add("-preset");
                psi.ArgumentList.Add("veryfast");
                psi.ArgumentList.Add("-crf");
                psi.ArgumentList.Add("22");
                psi.ArgumentList.Add("-pix_fmt");
                psi.ArgumentList.Add("yuv420p");
            }

            if (isAac)
            {
                psi.ArgumentList.Add("-c:a");
                psi.ArgumentList.Add("copy");
            }
            else
            {
                psi.ArgumentList.Add("-c:a");
                psi.ArgumentList.Add("aac");
                psi.ArgumentList.Add("-b:a");
                psi.ArgumentList.Add("192k");
                psi.ArgumentList.Add("-ac");
                psi.ArgumentList.Add("2");
            }

            psi.ArgumentList.Add("-movflags");
            psi.ArgumentList.Add("+faststart");
            psi.ArgumentList.Add(outputMp4Path);

            using var proc = Process.Start(psi);
            if (proc is null) return (false, "Could not start FFmpeg for MP4 finalization.");
            using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct);
            linked.CancelAfter(TimeSpan.FromMinutes(3));
            _ = proc.StandardOutput.ReadToEndAsync(linked.Token);
            var errTask = proc.StandardError.ReadToEndAsync(linked.Token);
            await proc.WaitForExitAsync(linked.Token);
            var err = await errTask;

            if (proc.ExitCode != 0 || !File.Exists(outputMp4Path) || new FileInfo(outputMp4Path).Length <= 4096)
                return (false, string.IsNullOrWhiteSpace(err) ? "FFmpeg MP4 conversion failed." : err.Trim().Split('\n').LastOrDefault());

            var verified = await ProbeMediaStreamsAsync(ffmpegExe, outputMp4Path, ct);
            if (!verified.HasVideo || !verified.HasAudio)
                return (false, "Finalized MP4 failed audio/video stream verification.");

            return (true, null);
        }
        catch (OperationCanceledException)
        {
            throw;
        }
        catch (Exception ex)
        {
            return (false, ex.Message);
        }
    }

    private static void CleanupTempFiles(string folder, string pattern)
    {
        try
        {
            foreach (var f in Directory.EnumerateFiles(folder, pattern))
            {
                try { File.Delete(f); } catch { }
            }
        }
        catch { }
    }

    private static bool DetectIsMp3(string partPath, string? sourceFormat, string? url)
    {
        // Bytes win over declared format: AAC/MP4 payloads mislabeled mp3
        // were previously accepted (loose frame-sync mask) and saved as
        // unplayable .mp3 files.
        var sniffed = EchoAudioSniffer.SniffFile(partPath);
        if (sniffed != EchoAudioContainer.Unknown)
            return sniffed == EchoAudioContainer.Mp3;
        if (string.Equals(sourceFormat, "mp3", StringComparison.OrdinalIgnoreCase))
            return true;
        return !string.IsNullOrWhiteSpace(url) &&
               url.Contains(".mp3", StringComparison.OrdinalIgnoreCase) &&
               string.IsNullOrWhiteSpace(sourceFormat);
    }

    private static async Task<bool> TranscodeWithFfmpegAsync(string ffmpegExe, string inputPath, string outputMp3Path, int bitrateKbps, CancellationToken ct)
    {
        try
        {
            var psi = new ProcessStartInfo(ffmpegExe)
            {
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
            };
            psi.ArgumentList.Add("-y");
            psi.ArgumentList.Add("-i");
            psi.ArgumentList.Add(inputPath);
            psi.ArgumentList.Add("-vn");
            psi.ArgumentList.Add("-c:a");
            psi.ArgumentList.Add("libmp3lame");
            psi.ArgumentList.Add("-b:a");
            psi.ArgumentList.Add($"{bitrateKbps}k");
            psi.ArgumentList.Add(outputMp3Path);

            using var proc = Process.Start(psi);
            if (proc is null) return false;
            using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct);
            linked.CancelAfter(TimeSpan.FromSeconds(60));
            await proc.WaitForExitAsync(linked.Token);
            return proc.ExitCode == 0;
        }
        catch { return false; }
    }

    private void UpdateM3uAndNotifyPlaylist(string playlistId, string playlistTitle, string destDir)
    {
        List<(string Title, string Artist, int Duration, string Path)> entries;
        IReadOnlyList<string> paths;
        var m3uPath = "";
        lock (_m3uGate)
        {
            lock (_gate)
            {
                entries = _jobs
                    .Where(j => !j.IsVideo &&
                                string.Equals(j.PlaylistId, playlistId, StringComparison.OrdinalIgnoreCase) &&
                                j.Status is EchoDownloadJobStatus.Completed or EchoDownloadJobStatus.SkippedExisting &&
                                File.Exists(j.DestinationPath))
                    .OrderBy(j => j.TrackIndex)
                    .Select(j => (j.Track.Title, j.Track.Artist, j.Track.DurationSeconds, j.DestinationPath))
                    .ToList();
            }
            if (entries.Count == 0) return;
            // Store internal .m3u8 playlist index under Makaw's profile directory
            // so the user's Downloads folder stays strictly single MP3/MP4 files.
            if (!string.IsNullOrWhiteSpace(_profilePath))
            {
                var playlistDir = Path.Combine(_profilePath, "playlists");
                m3uPath = EchoLibraryResolver.WritePlaylistM3u8(playlistDir, playlistTitle, entries);
            }
            paths = entries.Select(e => e.Path).ToArray();
        }
        PlaylistCompletedOrUpdated?.Invoke(playlistTitle, destDir, m3uPath, paths);
    }

    internal static string SanitizeSegment(string? raw, string fallback)
    {
        var rawText = (raw ?? "").Trim();
        if (string.IsNullOrWhiteSpace(rawText) || rawText.Contains("..", StringComparison.Ordinal) || FileExclusionFilter.ShouldExclude(rawText))
            return fallback;
        foreach (var part in rawText.Split(['/', '\\'], StringSplitOptions.RemoveEmptyEntries))
        {
            if (part is "." or ".." || FileExclusionFilter.ShouldExclude(part))
                return fallback;
        }
        var text = rawText;
        foreach (var ch in Path.GetInvalidFileNameChars())
            text = text.Replace(ch, '_');
        text = text.Trim('.', ' ');
        if (string.IsNullOrWhiteSpace(text) || FileExclusionFilter.ShouldExclude(text) || !BrowserDownloadName.IsAllowed(text))
            return fallback;
        return text.Length > 72 ? text[..72].Trim() : text;
    }

    /// <summary>Finds an already-saved copy of <paramref name="track"/> in
    /// the playlist folder by normalized artist|title, regardless of the
    /// "NN - " index prefix (Android _findExistingInFolder parity).</summary>
    internal static string? FindExistingInFolder(string destDir, EchoCatalogTrack track)
    {
        try
        {
            if (string.IsNullOrWhiteSpace(destDir) || !Directory.Exists(destDir)) return null;
            var wanted = EchoLibraryResolver.NormalizeMatchKey(track.Artist, track.Title);
            if (string.IsNullOrWhiteSpace(wanted)) return null;
            foreach (var path in Directory.EnumerateFiles(destDir))
            {
                var ext = Path.GetExtension(path).ToLowerInvariant();
                if (ext is not (".mp3" or ".m4a" or ".flac" or ".ogg" or ".mp4")) continue;
                if (FileExclusionFilter.ShouldExclude(path)) continue;
                var stem = Path.GetFileNameWithoutExtension(path);
                var key = SavedFileMatchKey(stem);
                if (string.Equals(key, wanted, StringComparison.OrdinalIgnoreCase) && new FileInfo(path).Length > 0)
                    return path;
            }
        }
        catch { }
        return null;
    }

    /// <summary>Parses a saved download filename ("01 - Artist - Title" or
    /// "Artist - Title") into the normalized artist|title match key.</summary>
    internal static string? SavedFileMatchKey(string stem)
    {
        if (string.IsNullOrWhiteSpace(stem)) return null;
        var s = stem.Trim();
        var indexMatch = Regex.Match(s, @"^\d+\s*-\s*");
        if (indexMatch.Success) s = s[indexMatch.Length..];
        var sep = s.IndexOf(" - ", StringComparison.Ordinal);
        if (sep <= 0) return null;
        var artist = s[..sep].Trim();
        var title = s[(sep + 3)..].Trim();
        if (artist.Length == 0 || title.Length == 0) return null;
        return EchoLibraryResolver.NormalizeMatchKey(artist, title);
    }

    internal static string BuildTrackFileName(int trackIndex, EchoCatalogTrack track, string ext)
    {
        // Android naming parity (_safeStemFor): cleaned "Artist - Title",
        // no index prefix, saved directly in the downloads folder.
        var cleaned = SongTitleCleaner.Clean(track.Title, track.Artist);
        var artist = SanitizeSegment(cleaned.Artist, "Artist");
        var title = SanitizeSegment(cleaned.Title, "Track");
        var stem = SanitizeSegment($"{artist} - {title}", $"track-{trackIndex:00}");
        var candidate = stem + ext;
        if (FileExclusionFilter.ShouldExclude(candidate) || !BrowserDownloadName.IsAllowed(candidate))
            candidate = $"track-{trackIndex:00}{ext}";
        return candidate;
    }

    private string JournalPath => Path.Combine(_profilePath, "echo-discover-queue.json");

    private void LoadQueueJournal()
    {
        if (string.IsNullOrWhiteSpace(_profilePath)) return;
        try
        {
            if (!File.Exists(JournalPath)) return;
            var loaded = JsonSerializer.Deserialize<List<EchoDownloadJob>>(File.ReadAllText(JournalPath));
            if (loaded is null) return;
            foreach (var job in loaded)
            {
                if (job.Status is EchoDownloadJobStatus.Downloading or EchoDownloadJobStatus.Transcoding or EchoDownloadJobStatus.Tagging)
                    job.Status = EchoDownloadJobStatus.Queued;
                _jobs.Add(job);
            }
        }
        catch { }
    }

    private void SaveJobUpdate(EchoDownloadJob job)
    {
        lock (_gate) { SaveQueueJournalLocked(); }
        JobChanged?.Invoke(job);
    }

    private void SaveQueueJournalLocked()
    {
        if (string.IsNullOrWhiteSpace(_profilePath)) return;
        try
        {
            Directory.CreateDirectory(_profilePath);
            var tmp = JournalPath + ".tmp";
            File.WriteAllText(tmp, JsonSerializer.Serialize(_jobs));
            File.Move(tmp, JournalPath, overwrite: true);
        }
        catch { }
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        lock (_gate)
        {
            foreach (var cts in _activeCts.Values)
            {
                try { cts.Cancel(); cts.Dispose(); } catch { }
            }
            _activeCts.Clear();
        }
        _workerSlots.Dispose();
        if (_ownsHttp) _http.Dispose();
    }
}
