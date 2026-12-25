using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;

namespace Makaw.Desktop.Platform;

/// <summary>One chat turn for <see cref="AiChatService"/>.</summary>
internal sealed record AiChatMessage(string Role, string Content);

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

    /// <summary>Streaming completion; <paramref name="onDelta"/> receives each chunk.</summary>
    internal async Task<string> StreamAsync(
        AiProviderEntry entry,
        IReadOnlyList<AiChatMessage> messages,
        Action<string> onDelta,
        CancellationToken ct,
        TimeSpan? timeout = null,
        bool streaming = true)
    {
        var uri = ResolveChatUri(entry);
        var isOllamaNative = string.Equals(entry.Kind, AiProviderKinds.Ollama, StringComparison.OrdinalIgnoreCase) &&
                             !uri.AbsolutePath.Contains("/chat/completions", StringComparison.OrdinalIgnoreCase);
        var model = string.IsNullOrWhiteSpace(entry.Model) ? "llama3.2" : entry.Model.Trim();
        var payload = JsonSerializer.Serialize(new
        {
            model,
            stream = streaming,
            messages = messages.Select(m => new { role = m.Role, content = m.Content }).ToArray(),
        });

        using var reqCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        if (timeout is { } t) reqCts.CancelAfter(t);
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

        using var resp = await _http.SendAsync(req, HttpCompletionOption.ResponseHeadersRead, reqCts.Token);
        if (!resp.IsSuccessStatusCode)
        {
            var errBody = await SafeReadAsync(resp, ct);
            throw new InvalidOperationException($"AI endpoint returned HTTP {(int)resp.StatusCode}: {Clip(errBody)}");
        }

        var sb = new StringBuilder();
        await using var stream = await resp.Content.ReadAsStreamAsync(reqCts.Token);
        using var reader = new StreamReader(stream, Encoding.UTF8);
        string? line;
        while (!reqCts.IsCancellationRequested && (line = await reader.ReadLineAsync(reqCts.Token)) is not null)
        {
            if (string.IsNullOrWhiteSpace(line)) continue;
            var text = ParseLineText(line, isOllamaNative);
            if (string.IsNullOrEmpty(text)) continue;
            sb.Append(text);
            onDelta(text);
        }
        return sb.ToString();
    }

    private static string ParseLineText(string line, bool isOllamaNative)
    {
        var data = line.Trim();
        if (data.StartsWith("data:", StringComparison.Ordinal))
        {
            data = data[5..].Trim();
            if (data.Length == 0 || data == "[DONE]") return "";
        }
        if (data.Length == 0 || data[0] != '{') return "";
        try
        {
            using var doc = JsonDocument.Parse(data);
            var root = doc.RootElement;
            if (isOllamaNative)
            {
                if (root.TryGetProperty("message", out var msg) &&
                    msg.TryGetProperty("content", out var content) &&
                    content.ValueKind == JsonValueKind.String)
                    return content.GetString() ?? "";
                if (root.TryGetProperty("response", out var resp) && resp.ValueKind == JsonValueKind.String)
                    return resp.GetString() ?? "";
                return "";
            }
            if (root.TryGetProperty("choices", out var choices) && choices.GetArrayLength() > 0)
            {
                var choice = choices[0];
                if (choice.TryGetProperty("delta", out var delta))
                {
                    var fromDelta = ExtractContentValue(delta);
                    if (fromDelta.Length > 0) return fromDelta;
                }
                if (choice.TryGetProperty("message", out var message))
                {
                    return ExtractContentValue(message);
                }
                if (choice.TryGetProperty("text", out var textEl) && textEl.ValueKind == JsonValueKind.String)
                    return textEl.GetString() ?? "";
            }
        }
        catch (JsonException) { }
        return "";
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
