using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;

namespace Makaw.Desktop.Platform;

/// <summary>One chat turn for <see cref="AiChatService"/>.</summary>
internal sealed record AiChatMessage(string Role, string Content, IReadOnlyList<string>? ImageDataUris = null);

internal sealed record AiAutoSwitchResult(
    string Text,
    AiProviderEntry UsedProvider,
    string UsedModel,
    bool Switched,
    IReadOnlyList<string> FailoverNotes);

/// <summary>
/// Unified AI chat over every configured provider kind:
/// Google Gemini (OpenAI-compatible endpoint for chat; native API is used
/// separately for audio), generic OpenAI-compatible APIs (OpenAI, Groq,
/// OpenRouter free models, LM Studio, custom agents), and native Ollama.
/// Supports streaming (SSE for OpenAI-compatible, NDJSON for Ollama) with
/// accumulated-text callbacks, plus model listing for picker population.
/// This is the single chat path reused by the Compass assistant, document
/// transforms, the standalone AI tool, and lyrics cleanup — no parallel
/// HTTP stacks per feature.
/// </summary>
internal sealed class AiChatService
{
    private readonly HttpClient _http;
    private readonly bool _ownsHttp;

    internal AiChatService(HttpClient? http = null)
    {
        _http = http ?? new HttpClient { Timeout = TimeSpan.FromMinutes(3) };
        _ownsHttp = http is null;
    }

    internal static string NormalizeBaseUrl(string baseUrl)
    {
        var b = (baseUrl ?? "").Trim().TrimEnd('/');
        return b;
    }

    /// <summary>Chat completions URI for a provider entry.</summary>
    internal static Uri ResolveChatUri(AiProviderEntry entry)
    {
        var baseUrl = NormalizeBaseUrl(entry.BaseUrl);
        if (string.Equals(entry.Kind, AiProviderKinds.Ollama, StringComparison.OrdinalIgnoreCase))
        {
            if (baseUrl.EndsWith("/chat/completions", StringComparison.OrdinalIgnoreCase) ||
                baseUrl.EndsWith("/v1/chat/completions", StringComparison.OrdinalIgnoreCase) ||
                baseUrl.EndsWith("/api/chat", StringComparison.OrdinalIgnoreCase))
                return new Uri(baseUrl);
            return new Uri(baseUrl + "/api/chat");
        }
        if (string.Equals(entry.Kind, AiProviderKinds.Gemini, StringComparison.OrdinalIgnoreCase))
        {
            if (baseUrl.EndsWith("/chat/completions", StringComparison.OrdinalIgnoreCase))
                return new Uri(baseUrl);
            var root = baseUrl.EndsWith("/openai", StringComparison.OrdinalIgnoreCase) ? baseUrl : baseUrl + "/openai";
            return new Uri(root + "/chat/completions");
        }
        if (baseUrl.EndsWith("/chat/completions", StringComparison.OrdinalIgnoreCase))
            return new Uri(baseUrl);
        return new Uri(baseUrl + "/chat/completions");
    }

    internal static Uri ResolveModelsUri(AiProviderEntry entry)
    {
        var baseUrl = NormalizeBaseUrl(entry.BaseUrl);
        if (string.Equals(entry.Kind, AiProviderKinds.Ollama, StringComparison.OrdinalIgnoreCase) &&
            !baseUrl.Contains("/v1", StringComparison.OrdinalIgnoreCase))
        {
            return new Uri(baseUrl + "/api/tags");
        }
        if (string.Equals(entry.Kind, AiProviderKinds.Gemini, StringComparison.OrdinalIgnoreCase))
        {
            var root = baseUrl.EndsWith("/openai", StringComparison.OrdinalIgnoreCase) ? baseUrl : baseUrl + "/openai";
            return new Uri(root + "/models");
        }
        if (baseUrl.EndsWith("/models", StringComparison.OrdinalIgnoreCase))
            return new Uri(baseUrl);
        if (baseUrl.EndsWith("/chat/completions", StringComparison.OrdinalIgnoreCase))
            return new Uri(baseUrl[..^"/chat/completions".Length] + "/models");
        return new Uri(baseUrl + "/models");
    }

    internal static bool IsLocalEndpoint(string? baseUrl)
    {
        if (string.IsNullOrWhiteSpace(baseUrl) || !Uri.TryCreate(baseUrl.Trim(), UriKind.Absolute, out var uri))
            return false;
        return uri.IsLoopback ||
               string.Equals(uri.Host, "localhost", StringComparison.OrdinalIgnoreCase) ||
               string.Equals(uri.Host, "127.0.0.1", StringComparison.OrdinalIgnoreCase) ||
               string.Equals(uri.Host, "::1", StringComparison.OrdinalIgnoreCase);
    }

    internal static IReadOnlyList<string> FallbackModelsFor(AiProviderEntry entry)
    {
        var url = entry.BaseUrl ?? "";
        if (string.Equals(entry.Kind, AiProviderKinds.Gemini, StringComparison.OrdinalIgnoreCase) ||
            url.Contains("generativelanguage.googleapis.com", StringComparison.OrdinalIgnoreCase))
            return ["gemini-3.5-flash-lite", "gemini-3.5-flash", "gemini-flash-lite-latest", "gemini-3.6-flash", "gemini-3.7-flash"];
        if (url.Contains("api.groq.com", StringComparison.OrdinalIgnoreCase))
            return ["qwen/qwen3.8-27b", "openai/gpt-oss-120b", "openai/gpt-oss-20b"];
        if (url.Contains("ollama.com", StringComparison.OrdinalIgnoreCase))
            return ["deepseek-v4.1-flash", "gpt-oss:20b", "gemma4:31b", "glm-5.3-flash"];
        if (url.Contains("openrouter.ai", StringComparison.OrdinalIgnoreCase))
            return ["openrouter/free"];
        return [];
    }

    internal static IReadOnlyList<(AiProviderEntry Provider, string Model)> BuildFailoverCandidates(
        AiProviderConfig config,
        AiProviderEntry primary)
    {
        var result = new List<(AiProviderEntry Provider, string Model)>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        void TryAdd(AiProviderEntry p, string? model)
        {
            var m = string.IsNullOrWhiteSpace(model) ? "llama3.2" : model.Trim();
            if (seen.Add($"{p.Id}::{m}")) result.Add((p, m));
        }

        // Round 1: active selected provider + model.
        TryAdd(primary, primary.Model);
        if (!config.AutoSwitch) return result;

        // Round 2: primary models of fast well-known cloud providers (Groq, Gemini,
        // Ollama Cloud, OpenRouter) BEFORE trying fallback models or custom proxies.
        var remoteOthers = config.Providers
            .Where(p => p.Enabled && !string.Equals(p.Id, primary.Id, StringComparison.OrdinalIgnoreCase))
            .Where(p => !IsLocalEndpoint(p.BaseUrl) && !string.IsNullOrWhiteSpace(p.ApiKey))
            .ToArray();
        var knownFastOthers = remoteOthers.Where(p => FallbackModelsFor(p).Count > 0).ToArray();
        var customOthers = remoteOthers.Where(p => FallbackModelsFor(p).Count == 0).ToArray();

        static string ResolveCandidateModel(AiProviderEntry p) =>
            !string.IsNullOrWhiteSpace(p.Model)
                ? p.Model
                : FallbackModelsFor(p).FirstOrDefault() ?? "llama3.2";

        foreach (var other in knownFastOthers)
        {
            TryAdd(other, ResolveCandidateModel(other));
        }

        // Round 3: fallback models on primary, then other fast cloud providers.
        foreach (var fb in FallbackModelsFor(primary)) TryAdd(primary, fb);
        foreach (var other in knownFastOthers)
        {
            foreach (var fb in FallbackModelsFor(other)) TryAdd(other, fb);
        }

        // Round 4: custom remote proxies (e.g. AgentRouter).
        foreach (var other in customOthers)
        {
            TryAdd(other, ResolveCandidateModel(other));
        }

        // Round 5: local offline providers (Ollama / LM Studio).
        if (!IsLocalEndpoint(primary.BaseUrl))
        {
            foreach (var local in config.Providers.Where(p => p.Enabled && !string.Equals(p.Id, primary.Id, StringComparison.OrdinalIgnoreCase) && IsLocalEndpoint(p.BaseUrl)))
            {
                TryAdd(local, local.Model);
            }
        }

        return result;
    }

    internal async Task<AiAutoSwitchResult> CompleteWithAutoFailoverAsync(
        AiProviderConfig config,
        AiProviderEntry primary,
        IReadOnlyList<AiChatMessage> messages,
        CancellationToken ct,
        TimeSpan? timeout = null)
    {
        var sb = new StringBuilder();
        return await StreamWithAutoFailoverAsync(
            config,
            primary,
            messages,
            chunk => sb.Append(chunk),
            onSwitching: (_, _, _) => sb.Clear(),
            ct,
            timeout,
            streaming: false);
    }

    internal async Task<AiAutoSwitchResult> StreamWithAutoFailoverAsync(
        AiProviderConfig config,
        AiProviderEntry primary,
        IReadOnlyList<AiChatMessage> messages,
        Action<string> onDelta,
        Action<AiProviderEntry, string, string>? onSwitching,
        CancellationToken ct,
        TimeSpan? timeout = null,
        bool streaming = true,
        int minResponseChars = 0,
        bool autoContinueOnLength = false)
    {
        var candidates = BuildFailoverCandidates(config, primary);
        var notes = new List<string>();
        var primaryModel = string.IsNullOrWhiteSpace(primary.Model) ? "llama3.2" : primary.Model.Trim();
        AiAutoSwitchResult? bestShortResult = null;

        for (var i = 0; i < candidates.Count; i++)
        {
            ct.ThrowIfCancellationRequested();
            var (candProvider, candModel) = candidates[i];
            var clone = new AiProviderEntry
            {
                Id = candProvider.Id,
                Name = candProvider.Name,
                Kind = candProvider.Kind,
                BaseUrl = candProvider.BaseUrl,
                ApiKey = candProvider.ApiKey,
                Model = candModel,
                Enabled = candProvider.Enabled,
            };

            if (i > 0)
            {
                var lastNote = notes.Count > 0 ? notes[^1] : "";
                onSwitching?.Invoke(candProvider, candModel, lastNote);
            }

            var attemptTimeout = timeout ?? (i > 0 && IsLocalEndpoint(candProvider.BaseUrl)
                ? TimeSpan.FromSeconds(4)
                : TimeSpan.FromSeconds(45));
            TimeSpan? firstByteTimeout = streaming && !IsLocalEndpoint(candProvider.BaseUrl)
                ? TimeSpan.FromSeconds(Math.Min(attemptTimeout.TotalSeconds, i == 0 ? 25 : 15))
                : null;

            var emitted = false;
            try
            {
                var (text, finishReason) = await StreamWithImageFallbackAsync(clone, messages, chunk =>
                {
                    emitted = true;
                    onDelta(chunk);
                }, ct, attemptTimeout, streaming, firstByteTimeout);

                if (!string.IsNullOrWhiteSpace(text))
                {
                    var trimmed = text.Trim();
                    if (autoContinueOnLength &&
                        (string.Equals(finishReason, "length", StringComparison.OrdinalIgnoreCase) ||
                         LooksCutOffMidSentence(trimmed)))
                    {
                        var contMessages = new List<AiChatMessage>(messages)
                        {
                            new("assistant", trimmed),
                            new("user", "Continue directly from the exact last word where your previous output stopped. Complete the unfinished sentence, any remaining sections, and the complete References / Works Cited / Bibliography section. Do NOT repeat earlier text and do NOT add preamble.")
                        };
                        try
                        {
                            var firstContChunk = true;
                            var (cont, _) = await StreamDetailedAsync(clone, contMessages, chunk =>
                            {
                                if (firstContChunk && !string.IsNullOrEmpty(chunk))
                                {
                                    firstContChunk = false;
                                    if (!char.IsWhiteSpace(trimmed[^1]) &&
                                        !char.IsWhiteSpace(chunk[0]) &&
                                        !".,;:!?)]}\"'”’".Contains(chunk[0]))
                                    {
                                        onDelta(" ");
                                    }
                                }
                                emitted = true;
                                onDelta(chunk);
                            }, ct, attemptTimeout, streaming);
                            var contTrimmed = (cont ?? "").TrimEnd();
                            if (!string.IsNullOrWhiteSpace(contTrimmed))
                            {
                                var contBody = contTrimmed.TrimStart('\r', '\n');
                                var needsSpace = contTrimmed == contBody &&
                                                 !char.IsWhiteSpace(trimmed[^1]) &&
                                                 contBody.Length > 0 &&
                                                 !char.IsWhiteSpace(contBody[0]) &&
                                                 !".,;:!?)]}\"'”’".Contains(contBody[0]);
                                trimmed = needsSpace
                                    ? $"{trimmed} {contBody}"
                                    : (contTrimmed.Length > contBody.Length ? $"{trimmed}{contTrimmed}" : $"{trimmed}{contBody}");
                            }
                        }
                        catch (Exception) when (!ct.IsCancellationRequested)
                        {
                        }
                    }

                    var visibleLength = System.Text.RegularExpressions.Regex.Replace(trimmed, @"<!--[\s\S]*?-->", "").Trim().Length;
                    var switched = !string.Equals(candProvider.Id, primary.Id, StringComparison.OrdinalIgnoreCase) ||
                                   !string.Equals(candModel, primaryModel, StringComparison.OrdinalIgnoreCase);
                    var candResult = new AiAutoSwitchResult(trimmed, candProvider, candModel, switched, notes);
                    if (minResponseChars <= 0 || visibleLength >= minResponseChars)
                        return candResult;

                    var bestVisible = bestShortResult is null
                        ? -1
                        : System.Text.RegularExpressions.Regex.Replace(bestShortResult.Text, @"<!--[\s\S]*?-->", "").Trim().Length;
                    if (bestShortResult is null || visibleLength > bestVisible || (visibleLength == bestVisible && trimmed.Length > bestShortResult.Text.Length))
                        bestShortResult = candResult;
                    notes.Add($"{candProvider.Name} ({candModel}): truncated ({visibleLength} visible / {trimmed.Length} raw chars)");
                    continue;
                }
                notes.Add($"{candProvider.Name} ({candModel}): empty reply");
            }
            catch (OperationCanceledException) when (ct.IsCancellationRequested)
            {
                throw;
            }
            catch (Exception ex) when (!emitted && (ex is HttpRequestException or InvalidOperationException or OperationCanceledException))
            {
                notes.Add($"{candProvider.Name} ({candModel}): {Clip(ex.Message)}");
            }
        }

        if (bestShortResult is not null)
            return bestShortResult;

        throw new InvalidOperationException(notes.Count > 0
            ? string.Join(" -> ", notes.Take(4))
            : "No configured AI model responded.");
    }

    /// <summary>Non-streaming completion. Returns trimmed response text.</summary>
    internal async Task<string> CompleteAsync(
        AiProviderEntry entry,
        IReadOnlyList<AiChatMessage> messages,
        CancellationToken ct,
        TimeSpan? timeout = null)
    {
        var sb = new StringBuilder();
        await StreamAsync(entry, messages, chunk => sb.Append(chunk), ct, timeout, streaming: false);
        return sb.ToString().Trim();
    }

    private static bool LooksCutOffMidSentence(string text)
    {
        var visible = System.Text.RegularExpressions.Regex.Replace(text ?? "", @"<!--[\s\S]*?-->", "").TrimEnd();
        if (visible.Length == 0) return false;
        var lines = visible.Split(['\r', '\n'], StringSplitOptions.RemoveEmptyEntries);
        if (lines.Length == 0) return false;
        var lastLine = lines[^1].TrimEnd();
        if (lastLine.Length == 0) return false;
        if (lastLine.Contains("http://", StringComparison.OrdinalIgnoreCase) ||
            lastLine.Contains("https://", StringComparison.OrdinalIgnoreCase) ||
            lastLine.Contains("doi.org", StringComparison.OrdinalIgnoreCase))
            return false;

        var lastChar = lastLine[^1];
        if (!char.IsLetter(lastChar)) return false;

        var words = lastLine.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
        if (words.Length >= 8 && !".!?:;)]\"”".Contains(lastChar))
            return true;

        return words.Length > 0 && System.Text.RegularExpressions.Regex.IsMatch(
            words[^1],
            "^(and|or|but|the|a|an|of|to|in|for|with|that|which|as|by|from|is|are|was|were|be|has|have|can|will|would|should|their|its|this|these|those|such|into|through|between|about|while|where|when)$",
            System.Text.RegularExpressions.RegexOptions.IgnoreCase);
    }

    /// <summary>Streaming completion; <paramref name="onDelta"/> receives each chunk.</summary>
    internal async Task<string> StreamAsync(
        AiProviderEntry entry,
        IReadOnlyList<AiChatMessage> messages,
        Action<string> onDelta,
        CancellationToken ct,
        TimeSpan? timeout = null,
        bool streaming = true)
    {
        var (text, _) = await StreamDetailedAsync(entry, messages, onDelta, ct, timeout, streaming);
        return text;
    }

    private async Task<(string Text, string? FinishReason)> StreamWithImageFallbackAsync(
        AiProviderEntry entry,
        IReadOnlyList<AiChatMessage> messages,
        Action<string> onDelta,
        CancellationToken ct,
        TimeSpan attemptTimeout,
        bool streaming,
        TimeSpan? firstByteTimeout = null)
    {
        var hasImages = messages.Any(m => m.ImageDataUris is { Count: > 0 });
        try
        {
            return await StreamDetailedAsync(entry, messages, onDelta, ct, attemptTimeout, streaming, firstByteTimeout);
        }
        catch (InvalidOperationException ex) when (hasImages &&
            (ex.Message.Contains("HTTP 400", StringComparison.Ordinal) ||
             ex.Message.Contains("HTTP 422", StringComparison.Ordinal)))
        {
            var textOnly = messages.Select(m => m with { ImageDataUris = null }).ToArray();
            return await StreamDetailedAsync(entry, textOnly, onDelta, ct, attemptTimeout, streaming, firstByteTimeout);
        }
    }

    internal async Task<(string Text, string? FinishReason)> StreamDetailedAsync(
        AiProviderEntry entry,
        IReadOnlyList<AiChatMessage> messages,
        Action<string> onDelta,
        CancellationToken ct,
        TimeSpan? timeout = null,
        bool streaming = true,
        TimeSpan? firstByteTimeout = null)
    {
        var uri = ResolveChatUri(entry);
        var isOllamaNative = string.Equals(entry.Kind, AiProviderKinds.Ollama, StringComparison.OrdinalIgnoreCase) &&
                             !uri.AbsolutePath.Contains("/chat/completions", StringComparison.OrdinalIgnoreCase);
        var model = string.IsNullOrWhiteSpace(entry.Model) ? "llama3.2" : entry.Model.Trim();
        var serializedMessages = messages.Select(m => SerializeMessage(m, isOllamaNative)).ToArray();
        var payload = JsonSerializer.Serialize(new
        {
            model,
            stream = streaming,
            messages = serializedMessages,
        });

        using var reqCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        if (timeout is { } t) reqCts.CancelAfter(t);
        var useFirstByteTimeout = streaming && firstByteTimeout is { } fbt && fbt < (timeout ?? TimeSpan.MaxValue);
        using var firstByteCts = useFirstByteTimeout ? CancellationTokenSource.CreateLinkedTokenSource(reqCts.Token) : null;
        if (firstByteCts is not null) firstByteCts.CancelAfter(firstByteTimeout!.Value);
        var initialToken = firstByteCts?.Token ?? reqCts.Token;

        using var req = new HttpRequestMessage(HttpMethod.Post, uri)
        {
            Content = new StringContent(payload, Encoding.UTF8, "application/json"),
        };
        if (!string.IsNullOrWhiteSpace(entry.ApiKey))
            req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", entry.ApiKey.Trim());
        if (string.Equals(entry.Kind, AiProviderKinds.OpenAiCompatible, StringComparison.OrdinalIgnoreCase) &&
            uri.Host.Contains("openrouter", StringComparison.OrdinalIgnoreCase))
        {
            req.Headers.TryAddWithoutValidation("HTTP-Referer", "https://makaw.invalid/");
            req.Headers.TryAddWithoutValidation("X-Title", "Makaw");
        }

        using var resp = await _http.SendAsync(req, HttpCompletionOption.ResponseHeadersRead, initialToken);
        if (!resp.IsSuccessStatusCode)
        {
            var errBody = await SafeReadAsync(resp, ct);
            throw new InvalidOperationException($"AI endpoint returned HTTP {(int)resp.StatusCode}: {Clip(errBody)}");
        }

        var sb = new StringBuilder();
        string? finishReason = null;
        await using var stream = await resp.Content.ReadAsStreamAsync(initialToken);
        using var reader = new StreamReader(stream, Encoding.UTF8);
        string? line;
        var receivedFirstText = false;
        while (!(receivedFirstText ? reqCts.IsCancellationRequested : initialToken.IsCancellationRequested) &&
               (line = await reader.ReadLineAsync(receivedFirstText ? reqCts.Token : initialToken)) is not null)
        {
            if (string.IsNullOrWhiteSpace(line)) continue;
            var (text, lineReason) = ParseLine(line, isOllamaNative);
            if (!string.IsNullOrWhiteSpace(lineReason))
                finishReason = lineReason;
            if (string.IsNullOrEmpty(text)) continue;
            receivedFirstText = true;
            sb.Append(text);
            onDelta(text);
        }
        return (sb.ToString(), finishReason);
    }

    private static Dictionary<string, object?> SerializeMessage(AiChatMessage message, bool isOllamaNative)
    {
        if (message.ImageDataUris is not { Count: > 0 } uris)
        {
            return new Dictionary<string, object?>
            {
                ["role"] = message.Role,
                ["content"] = message.Content,
            };
        }

        if (isOllamaNative)
        {
            var rawBase64 = uris
                .Select(u =>
                {
                    var idx = u.IndexOf("base64,", StringComparison.OrdinalIgnoreCase);
                    return idx >= 0 ? u[(idx + 7)..] : u;
                })
                .ToArray();
            return new Dictionary<string, object?>
            {
                ["role"] = message.Role,
                ["content"] = message.Content,
                ["images"] = rawBase64,
            };
        }

        var parts = new List<object>(1 + uris.Count)
        {
            new { type = "text", text = message.Content },
        };
        foreach (var uri in uris)
        {
            parts.Add(new { type = "image_url", image_url = new { url = uri } });
        }
        return new Dictionary<string, object?>
        {
            ["role"] = message.Role,
            ["content"] = parts.ToArray(),
        };
    }

    private static (string Text, string? FinishReason) ParseLine(string line, bool isOllamaNative)
    {
        var data = line.Trim();
        if (data.StartsWith("data:", StringComparison.Ordinal))
        {
            data = data[5..].Trim();
            if (data.Length == 0 || data == "[DONE]") return ("", null);
        }
        if (data.Length == 0 || data[0] != '{') return ("", null);
        try
        {
            using var doc = JsonDocument.Parse(data);
            var root = doc.RootElement;
            if (isOllamaNative)
            {
                string? doneReason = null;
                if (root.TryGetProperty("done_reason", out var dr) && dr.ValueKind == JsonValueKind.String)
                    doneReason = dr.GetString();
                if (root.TryGetProperty("message", out var msg) &&
                    msg.TryGetProperty("content", out var content) &&
                    content.ValueKind == JsonValueKind.String)
                    return (content.GetString() ?? "", doneReason);
                if (root.TryGetProperty("response", out var resp) && resp.ValueKind == JsonValueKind.String)
                    return (resp.GetString() ?? "", doneReason);
                return ("", doneReason);
            }
            if (root.TryGetProperty("choices", out var choices) && choices.GetArrayLength() > 0)
            {
                var choice = choices[0];
                string? finishReason = null;
                if (choice.TryGetProperty("finish_reason", out var fr) && fr.ValueKind == JsonValueKind.String)
                    finishReason = fr.GetString();
                if (choice.TryGetProperty("delta", out var delta))
                {
                    var fromDelta = ExtractContentValue(delta);
                    if (fromDelta.Length > 0) return (fromDelta, finishReason);
                }
                if (choice.TryGetProperty("message", out var message))
                {
                    return (ExtractContentValue(message), finishReason);
                }
                if (choice.TryGetProperty("text", out var textEl) && textEl.ValueKind == JsonValueKind.String)
                    return (textEl.GetString() ?? "", finishReason);
                return ("", finishReason);
            }
        }
        catch (JsonException) { }
        return ("", null);
    }

    private static string ExtractContentValue(JsonElement holder)
    {
        if (!holder.TryGetProperty("content", out var content)) return "";
        if (content.ValueKind == JsonValueKind.String) return content.GetString() ?? "";
        if (content.ValueKind == JsonValueKind.Array)
        {
            var sb = new StringBuilder();
            foreach (var part in content.EnumerateArray())
            {
                if (part.ValueKind == JsonValueKind.Object &&
                    part.TryGetProperty("text", out var t) && t.ValueKind == JsonValueKind.String)
                    sb.Append(t.GetString());
            }
            return sb.ToString();
        }
        return "";
    }

    internal async Task<IReadOnlyList<string>> ListModelsAsync(AiProviderEntry entry, CancellationToken ct)
    {
        var uri = ResolveModelsUri(entry);
        using var req = new HttpRequestMessage(HttpMethod.Get, uri);
        if (!string.IsNullOrWhiteSpace(entry.ApiKey))
            req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", entry.ApiKey.Trim());
        using var resp = await _http.SendAsync(req, ct);
        if (!resp.IsSuccessStatusCode)
            throw new InvalidOperationException($"Models endpoint returned HTTP {(int)resp.StatusCode}.");
        var json = await resp.Content.ReadAsStringAsync(ct);
        using var doc = JsonDocument.Parse(json);
        var models = new List<string>();
        if (doc.RootElement.TryGetProperty("data", out var data) && data.ValueKind == JsonValueKind.Array)
        {
            foreach (var m in data.EnumerateArray())
            {
                if (m.TryGetProperty("id", out var id) && id.ValueKind == JsonValueKind.String && !string.IsNullOrWhiteSpace(id.GetString()))
                    models.Add(id.GetString()!);
            }
        }
        else if (doc.RootElement.TryGetProperty("models", out var modelsArr) && modelsArr.ValueKind == JsonValueKind.Array)
        {
            foreach (var m in modelsArr.EnumerateArray())
            {
                var name = m.TryGetProperty("name", out var n) ? n.GetString() : null;
                if (string.IsNullOrWhiteSpace(name)) continue;
                models.Add(name!);
            }
        }
        return models;
    }

    private static async Task<string> SafeReadAsync(HttpResponseMessage resp, CancellationToken ct)
    {
        try { return await resp.Content.ReadAsStringAsync(ct); }
        catch { return ""; }
    }

    private static string Clip(string text) => text.Length > 200 ? text[..200] + "…" : text;

    public void Dispose()
    {
        if (_ownsHttp) _http.Dispose();
    }
}
