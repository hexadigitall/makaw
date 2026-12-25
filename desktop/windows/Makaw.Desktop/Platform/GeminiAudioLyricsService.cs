using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

/// <summary>Result of a Gemini audio-to-LRC transcription/alignment.</summary>
internal sealed record GeminiLyricsResult(
    IReadOnlyList<(TimeSpan Timestamp, string Text)> Lines,
    string ModelUsed,
    IReadOnlyList<string> Warnings);

/// <summary>
/// Audio-grounded Gemini lyric transcription (Windows parity with Android
/// `gemini_audio_lyrics_provider.dart`): inline base64 for ≤8 MB, resumable
/// Gemini Files API upload for larger tracks (always deleted remotely),
/// model fallback queue, and fail-closed <see cref="FileExclusionFilter"/>
/// privacy blocking before any file I/O or network request.
/// </summary>
internal static partial class GeminiAudioLyricsService
{
    internal const int InlineThresholdBytes = 8 * 1024 * 1024;
    internal const int MaxFileSizeBytes = 50 * 1024 * 1024;

    internal static readonly IReadOnlyList<string> FallbackModels =
        ["gemini-2.5-flash", "gemini-3.8-flash", "gemini-3.5-flash", "gemini-2.0-flash"];

    internal static async Task<GeminiLyricsResult> TranscribeAsync(
        string apiKey,
        string? configuredModel,
        string filePath,
        string title,
        string artist,
        TimeSpan? duration,
        string? existingLyrics,
        HttpClient? http = null,
        Action<string>? onStatus = null,
        CancellationToken ct = default)
    {
        if (FileExclusionFilter.ShouldExclude(filePath))
        {
            throw new InvalidOperationException("Private or excluded audio tracks are blocked from cloud upload for privacy.");
        }
        if (!File.Exists(filePath))
            throw new InvalidOperationException("Audio file not found on device.");
        var sizeBytes = new FileInfo(filePath).Length;
        if (sizeBytes <= 0)
            throw new InvalidOperationException("Audio file appears empty.");
        if (sizeBytes > MaxFileSizeBytes)
            throw new InvalidOperationException($"Audio file exceeds {MaxFileSizeBytes / (1024 * 1024)} MB cloud upload limit.");

        var key = (apiKey ?? "").Trim();
        if (key.Length == 0)
            throw new InvalidOperationException("No Gemini API key configured. Add one via AI Providers (gear in the AI tool).");

        var mimeType = MimeTypeForPath(filePath);
        var prompt = BuildPrompt(title, artist, duration, existingLyrics);
        var ownsClient = http is null;
        var client = http ?? new HttpClient { Timeout = TimeSpan.FromMinutes(3) };
        string? uploadedFileName = null;
        try
        {
            object audioPart;
            if (sizeBytes <= InlineThresholdBytes)
            {
                onStatus?.Invoke($"Encoding audio ({sizeBytes / (1024.0 * 1024.0):0.0} MB)…");
                var bytes = await File.ReadAllBytesAsync(filePath, ct);
                audioPart = new { inline_data = new { mime_type = mimeType, data = Convert.ToBase64String(bytes) } };
            }
            else
            {
                onStatus?.Invoke($"Uploading audio via Gemini Files API ({sizeBytes / (1024.0 * 1024.0):0.0} MB)…");
                var uploaded = await ResumableUploadAsync(client, key, filePath, sizeBytes, mimeType, ct);
                uploadedFileName = uploaded.FileName;
                audioPart = new { file_data = new { mime_type = mimeType, file_uri = uploaded.FileUri } };
            }

            string? lastErr = null;
            foreach (var model in BuildModelQueue(configuredModel))
            {
                onStatus?.Invoke($"Listening & generating synced lyrics ({model})…");
                var uri = $"https://generativelanguage.googleapis.com/v1beta/models/{Uri.EscapeDataString(model)}:generateContent?key={Uri.EscapeDataString(key)}";
                var body = JsonSerializer.Serialize(new
                {
                    contents = new[]
                    {
                        new
                        {
                            role = "user",
                            parts = new object[] { new { text = prompt }, audioPart },
                        },
                    },
                    generationConfig = new { temperature = 0.2 },
                });
                using var req = new HttpRequestMessage(HttpMethod.Post, uri)
                {
                    Content = new StringContent(body, Encoding.UTF8, "application/json"),
                };
                using var resp = await client.SendAsync(req, ct);
                var text = await resp.Content.ReadAsStringAsync(ct);
                if (resp.IsSuccessStatusCode)
                {
                    var raw = ExtractCandidateText(text);
                    var (lines, warnings) = SanitizeLrc(raw, duration);
                    if (lines.Count == 0)
                    {
                        throw new InvalidOperationException("AI could not detect timestamped vocals in this track. Try aligning existing lyrics or tap-to-sync stamping.");
                    }
                    return new GeminiLyricsResult(lines, model, warnings);
                }
                if ((int)resp.StatusCode is 401 or 403)
                    throw new InvalidOperationException("Gemini API key rejected (HTTP auth error). Check the AI Providers settings.");
                lastErr = $"HTTP {(int)resp.StatusCode}: {Clip(ExtractErrorMessage(text))}";
                if ((int)resp.StatusCode is not (404 or 429 or 500 or 503))
                    break;
            }
            throw new InvalidOperationException(lastErr ?? "Gemini lyrics generation failed.");
        }
        finally
        {
            if (!string.IsNullOrEmpty(uploadedFileName))
                await DeleteRemoteFileAsync(client, key, uploadedFileName, ct);
            if (ownsClient) client.Dispose();
        }
    }

    private static async Task<(string FileName, string FileUri)> ResumableUploadAsync(
        HttpClient client, string apiKey, string filePath, long sizeBytes, string mimeType, CancellationToken ct)
    {
        var initUri = $"https://generativelanguage.googleapis.com/upload/v1beta/files?key={Uri.EscapeDataString(apiKey)}";
        using var initReq = new HttpRequestMessage(HttpMethod.Post, initUri)
        {
            Content = new StringContent(JsonSerializer.Serialize(new { file = new { display_name = Path.GetFileName(filePath) } }), Encoding.UTF8, "application/json"),
        };
        initReq.Headers.TryAddWithoutValidation("X-Goog-Upload-Protocol", "resumable");
        initReq.Headers.TryAddWithoutValidation("X-Goog-Upload-Command", "start");
        initReq.Headers.TryAddWithoutValidation("X-Goog-Upload-Header-Content-Length", sizeBytes.ToString());
        initReq.Headers.TryAddWithoutValidation("X-Goog-Upload-Header-Content-Type", mimeType);
        using var initResp = await client.SendAsync(initReq, ct);
        if (!initResp.IsSuccessStatusCode)
        {
            if ((int)initResp.StatusCode is 401 or 403)
                throw new InvalidOperationException("Gemini API key rejected during file upload.");
            throw new InvalidOperationException($"Upload init failed (HTTP {(int)initResp.StatusCode}).");
        }
        if (!initResp.Headers.TryGetValues("x-goog-upload-url", out var urls) || urls.FirstOrDefault() is not { Length: > 0 } uploadUrl)
            throw new InvalidOperationException("Gemini Files API did not return an upload URL.");

        var bytes = await File.ReadAllBytesAsync(filePath, ct);
        using var uploadReq = new HttpRequestMessage(HttpMethod.Post, uploadUrl)
        {
            Content = new ByteArrayContent(bytes),
        };
        uploadReq.Headers.TryAddWithoutValidation("X-Goog-Upload-Offset", "0");
        uploadReq.Headers.TryAddWithoutValidation("X-Goog-Upload-Command", "upload, finalize");
        using var uploadResp = await client.SendAsync(uploadReq, ct);
        if (!uploadResp.IsSuccessStatusCode)
            throw new InvalidOperationException($"Audio upload failed (HTTP {(int)uploadResp.StatusCode}).");
        var payloadText = await uploadResp.Content.ReadAsStringAsync(ct);
        using var doc = JsonDocument.Parse(payloadText);
        var fileMap = doc.RootElement.TryGetProperty("file", out var f) && f.ValueKind == JsonValueKind.Object ? f : doc.RootElement;
        var fileName = fileMap.TryGetProperty("name", out var n) ? n.GetString() ?? "" : "";
        var fileUri = fileMap.TryGetProperty("uri", out var u) ? u.GetString() ?? "" : "";
        if (fileUri.Length == 0)
            throw new InvalidOperationException("Uploaded file metadata missing URI.");

        var state = fileMap.TryGetProperty("state", out var st) ? (st.GetString() ?? "").ToUpperInvariant() : "";
        if (state == "PROCESSING" && fileName.Length > 0)
        {
            var cleanName = fileName.StartsWith("files/", StringComparison.Ordinal) ? fileName : "files/" + fileName;
            var pollUri = $"https://generativelanguage.googleapis.com/v1beta/{cleanName}?key={Uri.EscapeDataString(apiKey)}";
            for (var attempt = 0; attempt < 5 && state == "PROCESSING"; attempt++)
            {
                await Task.Delay(1500, ct);
                using var pollResp = await client.GetAsync(pollUri, ct);
                if (!pollResp.IsSuccessStatusCode) continue;
                var pollText = await pollResp.Content.ReadAsStringAsync(ct);
                using var pollDoc = JsonDocument.Parse(pollText);
                var pollMap = pollDoc.RootElement.TryGetProperty("file", out var pf) && pf.ValueKind == JsonValueKind.Object ? pf : pollDoc.RootElement;
                state = pollMap.TryGetProperty("state", out var pst) ? (pst.GetString() ?? "").ToUpperInvariant() : "";
                if (state == "FAILED")
                    throw new InvalidOperationException("Uploaded audio could not be processed by Gemini.");
            }
        }
        return (fileName, fileUri);
    }

    private static async Task DeleteRemoteFileAsync(HttpClient client, string apiKey, string fileName, CancellationToken ct)
    {
        try
        {
            var cleanName = fileName.StartsWith("files/", StringComparison.Ordinal) ? fileName : "files/" + fileName;
            var uri = $"https://generativelanguage.googleapis.com/v1beta/{cleanName}?key={Uri.EscapeDataString(apiKey)}";
            using var req = new HttpRequestMessage(HttpMethod.Delete, uri);
            using var resp = await client.SendAsync(req, ct);
        }
        catch { }
    }

    internal static List<string> BuildModelQueue(string? configured)
    {
        var queue = new List<string>();
        if (!string.IsNullOrWhiteSpace(configured)) queue.Add(configured.Trim());
        foreach (var m in FallbackModels)
        {
            if (!queue.Contains(m)) queue.Add(m);
        }
        return queue;
    }

    internal static string MimeTypeForPath(string filePath) => Path.GetExtension(filePath).ToLowerInvariant() switch
    {
        ".m4a" => "audio/mp4",
        ".aac" => "audio/aac",
        ".wav" => "audio/wav",
        ".ogg" => "audio/ogg",
        ".opus" => "audio/opus",
        ".flac" => "audio/flac",
        ".webm" => "audio/webm",
        _ => "audio/mpeg",
    };

    private static string BuildPrompt(string title, string artist, TimeSpan? duration, string? existingLyrics)
    {
        var trackInfo = $"Track: \"{title}\" by \"{artist}\".";
        var durHint = duration is { TotalSeconds: > 0 } d
            ? $" Duration: {(int)d.TotalMinutes}:{d.Seconds:00}."
            : "";
        if (!string.IsNullOrWhiteSpace(existingLyrics))
        {
            return $"""
                You are a precise audio-to-lyric LRC aligner.
                {trackInfo}{durHint}
                Listen carefully to the attached audio and assign accurate [mm:ss.xx] timestamps to the exact lyric lines supplied below.
                Rules:
                1. Keep the supplied wording intact; do not invent extra verses or commentary.
                2. Output ONLY valid LRC lines formatted as [mm:ss.xx]Lyric text — no markdown code fences, headers, or explanations.
                3. Keep timestamps strictly increasing and within the song duration.

                Supplied lyrics:
                {existingLyrics.Trim()}
                """;
        }
        return $"""
            You are a precise audio-to-lyric LRC transcriber.
            {trackInfo}{durHint}
            Listen carefully to the vocals in the attached audio and transcribe all sung/spoken lyric lines with accurate [mm:ss.xx] timestamps matching when each line begins.
            Rules:
            1. Output ONLY valid LRC lines formatted as [mm:ss.xx]Lyric text — no markdown code fences, metadata tags, or explanations.
            2. Break naturally at vocal phrasing boundaries (one line per phrase).
            3. Keep timestamps strictly increasing and within the song duration. Do not loop a repeated phrase artificially.
            """;
    }

    private static string ExtractCandidateText(string json)
    {
        try
        {
            using var doc = JsonDocument.Parse(json);
            if (!doc.RootElement.TryGetProperty("candidates", out var candidates) || candidates.ValueKind != JsonValueKind.Array || candidates.GetArrayLength() == 0)
                return "";
            var first = candidates[0];
            if (!first.TryGetProperty("content", out var content) || !content.TryGetProperty("parts", out var parts) || parts.ValueKind != JsonValueKind.Array)
                return "";
            var sb = new StringBuilder();
            foreach (var part in parts.EnumerateArray())
            {
                if (part.TryGetProperty("text", out var t) && t.ValueKind == JsonValueKind.String)
                    sb.Append(t.GetString());
            }
            return sb.ToString();
        }
        catch { return ""; }
    }

    private static string ExtractErrorMessage(string body)
    {
        try
        {
            using var doc = JsonDocument.Parse(body);
            if (doc.RootElement.TryGetProperty("error", out var err) && err.TryGetProperty("message", out var msg) && msg.ValueKind == JsonValueKind.String)
            {
                var s = msg.GetString() ?? "";
                if (s.Length > 0) return s;
            }
        }
        catch { }
        return Clip(body);
    }

    private static string Clip(string text) => text.Length > 140 ? text[..140] + "…" : text;

    /// <summary>Sanitizes raw AI output into strictly-increasing timestamped
    /// lines: drops metadata/ad lines and out-of-duration stamps, dedupes.</summary>
    internal static (IReadOnlyList<(TimeSpan Timestamp, string Text)> Lines, IReadOnlyList<string> Warnings) SanitizeLrc(string? raw, TimeSpan? duration)
    {
        var warnings = new List<string>();
        var lines = new List<(TimeSpan, string)>();
        if (string.IsNullOrWhiteSpace(raw)) return (lines, warnings);
        var lastTs = TimeSpan.MinValue;
        string? lastText = null;
        foreach (var rawLine in raw.Replace("\r\n", "\n").Split('\n'))
        {
            var line = rawLine.Trim().Trim('`');
            if (line.Length == 0) continue;
            var m = LrcLineRegex().Match(line);
            if (!m.Success) continue;
            if (!int.TryParse(m.Groups[1].Value, out var min) || !int.TryParse(m.Groups[2].Value, out var sec)) continue;
            var cs = 0;
            if (m.Groups[3].Success)
            {
                var frac = m.Groups[3].Value;
                cs = int.TryParse(frac.Length == 1 ? frac + "0" : frac[..2], out var cv) ? cv : 0;
            }
            var text = m.Groups[4].Value.Trim();
            // Strip URL tokens in-place; drop the line only if nothing remains.
            text = Regex.Replace(text, @"https?://\S+|www\.\S+", "", RegexOptions.IgnoreCase).Trim();
            text = Regex.Replace(text, @"\s{2,}", " ");
            if (text.Length == 0) { warnings.Add("Dropped URL-only line."); continue; }
            if (IsMetadataOrAdLine(text)) { warnings.Add("Dropped metadata/ad line: " + Clip(text)); continue; }
            var ts = TimeSpan.FromMinutes(min) + TimeSpan.FromSeconds(sec) + TimeSpan.FromMilliseconds(cs * 10);
            if (duration is { TotalSeconds: > 0 } d && ts > d + TimeSpan.FromSeconds(2))
            {
                warnings.Add("Dropped line beyond track duration: " + Clip(text));
                continue;
            }
            if (ts <= lastTs) { warnings.Add("Dropped non-increasing timestamp: " + Clip(text)); continue; }
            if (string.Equals(text, lastText, StringComparison.OrdinalIgnoreCase)) continue;
            lines.Add((ts, text));
            lastTs = ts;
            lastText = text;
        }
        return (lines, warnings);
    }

    private static bool IsMetadataOrAdLine(string text)
    {
        var t = text.Trim();
        if (t.StartsWith("[", StringComparison.Ordinal)) return true;
        var lower = t.ToLowerInvariant();
        return lower.Contains("subscribe") || lower.Contains("spotify") || lower.Contains("apple music") ||
               lower.StartsWith("lyrics powered by") || lower.StartsWith("generated by") ||
               lower.StartsWith("transcribed by");
    }

    [GeneratedRegex(@"^\[(\d{1,3}):(\d{2})(?:\.(\d{1,2}))?\]\s*(.+)$")]
    private static partial Regex LrcLineRegex();
}
