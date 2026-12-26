using System.Text.Json;

namespace Makaw.Desktop.Platform;

/// <summary>Provider kinds understood by <see cref="AiChatService"/>.</summary>
internal static class AiProviderKinds
{
    internal const string Gemini = "gemini";
    internal const string OpenAiCompatible = "openai-compatible";
    internal const string Ollama = "ollama";

    internal static readonly string[] All = [Gemini, OpenAiCompatible, Ollama];
}

/// <summary>One configurable AI provider/agent endpoint (free local, free
/// cloud tier, or user-supplied API). Secrets are DPAPI-encrypted at rest
/// via <see cref="PrivacyDpapi"/> (same pattern as Echo self-hosted sources).</summary>
internal sealed class AiProviderEntry
{
    public string Id { get; set; } = Guid.NewGuid().ToString("N");
    public string Name { get; set; } = "";
    public string Kind { get; set; } = AiProviderKinds.OpenAiCompatible;
    public string BaseUrl { get; set; } = "";
    public string ApiKey { get; set; } = "";
    public string Model { get; set; } = "";
    public bool Enabled { get; set; } = true;
}

internal sealed class AiProviderConfig
{
    public List<AiProviderEntry> Providers { get; set; } = [];
    public string ActiveId { get; set; } = "";
    public bool AutoSwitch { get; set; } = true;

    internal AiProviderEntry? Active => Providers.FirstOrDefault(p => string.Equals(p.Id, ActiveId, StringComparison.Ordinal)) ?? Providers.FirstOrDefault(p => p.Enabled);
}

/// <summary>
/// Persists the AI provider registry (free local Ollama/LM Studio, free-tier
/// Gemini/Groq/OpenRouter, plus user-inserted custom agents/endpoints) to
/// `ai-providers.dpapi` under the profile. First load seeds free defaults
/// and imports the legacy Compass assistant endpoint (if present) as a
/// custom provider so existing setups keep working.
/// </summary>
internal static class AiProviderConfigStore
{
    internal const string FileName = "ai-providers.dpapi";

    private static readonly JsonSerializerOptions JsonOptions = new() { PropertyNameCaseInsensitive = true };

    internal static string StorePath(string profilePath) => Path.Combine(profilePath, FileName);

    internal static AiProviderConfig Defaults() => new()
    {
        ActiveId = "ollama-local",
        AutoSwitch = true,
        Providers =
        [
            new AiProviderEntry { Id = "ollama-local", Name = "Ollama (local, free)", Kind = AiProviderKinds.Ollama, BaseUrl = "http://localhost:11434", Model = "llama3.2", Enabled = true },
            new AiProviderEntry { Id = "lmstudio-local", Name = "LM Studio (local, free)", Kind = AiProviderKinds.OpenAiCompatible, BaseUrl = "http://localhost:1234/v1", Model = "", Enabled = true },
            new AiProviderEntry { Id = "gemini", Name = "Google Gemini (free tier key)", Kind = AiProviderKinds.Gemini, BaseUrl = "https://generativelanguage.googleapis.com/v1beta", Model = "gemini-3.5-flash-lite", Enabled = true },
            new AiProviderEntry { Id = "groq", Name = "Groq (free tier key)", Kind = AiProviderKinds.OpenAiCompatible, BaseUrl = "https://api.groq.com/openai/v1", Model = "qwen/qwen3.8-27b", Enabled = true },
            new AiProviderEntry { Id = "ollama-cloud", Name = "Ollama Cloud (API key)", Kind = AiProviderKinds.Ollama, BaseUrl = "https://ollama.com", Model = "deepseek-v4.1-flash", Enabled = true },
            new AiProviderEntry { Id = "openrouter", Name = "OpenRouter (free models key)", Kind = AiProviderKinds.OpenAiCompatible, BaseUrl = "https://openrouter.ai/api/v1", Model = "openrouter/free", Enabled = true },
        ],
    };

    internal static AiProviderConfig Load(string profilePath, string? legacyAssistantJsonPath = null)
    {
        try
        {
            var path = StorePath(profilePath);
            if (File.Exists(path))
            {
                var plain = PrivacyDpapi.UnprotectBytes(File.ReadAllBytes(path));
                var parsed = JsonSerializer.Deserialize<AiProviderConfig>(plain, JsonOptions);
                if (parsed is not null && parsed.Providers.Count > 0)
                    return parsed;
            }
        }
        catch { }

        var seeded = Defaults();
        ImportLegacyAssistant(seeded, legacyAssistantJsonPath);
        try { Save(profilePath, seeded); }
        catch { }
        return seeded;
    }

    private static void ImportLegacyAssistant(AiProviderConfig config, string? legacyPath)
    {
        if (string.IsNullOrEmpty(legacyPath)) return;
        try
        {
            if (!File.Exists(legacyPath)) return;
            using var doc = JsonDocument.Parse(File.ReadAllText(legacyPath));
            var root = doc.RootElement;
            var endpoint = root.TryGetProperty("EndpointUrl", out var ep) ? ep.GetString() ?? "" : "";
            var model = root.TryGetProperty("Model", out var mo) ? mo.GetString() ?? "" : "";
            var key = root.TryGetProperty("ApiKey", out var ke) ? ke.GetString() ?? "" : "";
            if (string.IsNullOrWhiteSpace(endpoint)) return;
            var isOllama = endpoint.Contains("11434", StringComparison.Ordinal);
            config.Providers.Add(new AiProviderEntry
            {
                Id = "legacy-assistant",
                Name = "Imported Compass endpoint",
                Kind = isOllama ? AiProviderKinds.Ollama : AiProviderKinds.OpenAiCompatible,
                BaseUrl = endpoint,
                ApiKey = key,
                Model = model,
                Enabled = true,
            });
            // Only auto-activate the import when it isn't the seeded local default.
            if (!isOllama) config.ActiveId = "legacy-assistant";
        }
        catch { }
    }

    internal static void Save(string profilePath, AiProviderConfig config)
    {
        if (string.IsNullOrWhiteSpace(profilePath)) return;
        Directory.CreateDirectory(profilePath);
        var path = StorePath(profilePath);
        var plain = JsonSerializer.SerializeToUtf8Bytes(config, JsonOptions);
        var encrypted = PrivacyDpapi.ProtectBytes(plain);
        var tmp = path + ".tmp";
        File.WriteAllBytes(tmp, encrypted);
        File.Move(tmp, path, overwrite: true);
    }
}
