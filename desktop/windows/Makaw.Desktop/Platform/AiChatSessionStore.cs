using System.Text.Json;
using System.Text.RegularExpressions;

namespace Makaw.Desktop.Platform;

internal sealed record AiAttachmentRecord(
    string Id,
    string Kind,
    string Label,
    string Source,
    string ExtractedContext,
    string? ImageDataUri = null);

internal sealed record AiStoredMessage(
    string Role,
    string Body,
    string Timestamp,
    List<AiAttachmentRecord>? Attachments = null);

internal sealed class AiChatSession
{
    public string Id { get; set; } = Guid.NewGuid().ToString("N")[..10];
    public string Title { get; set; } = "New Chat";
    public bool Pinned { get; set; }
    public DateTime CreatedUtc { get; set; } = DateTime.UtcNow;
    public DateTime UpdatedUtc { get; set; } = DateTime.UtcNow;
    public List<AiStoredMessage> Messages { get; set; } = [];
}

internal sealed class AiChatWorkspaceState
{
    public string ActiveSessionId { get; set; } = "";
    public List<AiChatSession> Sessions { get; set; } = [];
}

/// <summary>
/// Persists named Makaw AI chat sessions (create, search, rename, pin, delete)
/// atomically to <c>ai-chats.json</c> under the active desktop profile folder.
/// </summary>
internal static class AiChatSessionStore
{
    internal const string WelcomeText =
        "Ask anything, attach files, links, code repos, or images, or export replies to DOCX, PDF, HTML, XLSX, PPTX, LaTeX, SVG, Markdown, and code files. Configure free/local and API providers via Providers…";

    private const int MaxPersistedImageUriChars = 524_288;
    private static readonly JsonSerializerOptions JsonOptions = new() { WriteIndented = true };

    internal static string FilePathFor(string profilePath)
    {
        var dir = string.IsNullOrWhiteSpace(profilePath)
            ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Makaw", "Desktop")
            : profilePath;
        return Path.Combine(dir, "ai-chats.json");
    }

    internal static AiChatSession CreateDefaultSession() => new()
    {
        Id = Guid.NewGuid().ToString("N")[..10],
        Title = "New Chat",
        Pinned = false,
        CreatedUtc = DateTime.UtcNow,
        UpdatedUtc = DateTime.UtcNow,
        Messages =
        [
            new AiStoredMessage("Makaw AI", WelcomeText, DateTime.Now.ToString("HH:mm")),
        ],
    };

    internal static AiChatWorkspaceState Load(string profilePath)
    {
        var path = FilePathFor(profilePath);
        try
        {
            if (File.Exists(path))
            {
                var json = File.ReadAllText(path);
                if (!string.IsNullOrWhiteSpace(json))
                {
                    var state = JsonSerializer.Deserialize<AiChatWorkspaceState>(json, JsonOptions);
                    if (state is not null && state.Sessions.Count > 0)
                    {
                        foreach (var s in state.Sessions)
                        {
                            if (string.IsNullOrWhiteSpace(s.Id))
                                s.Id = Guid.NewGuid().ToString("N")[..10];
                            if (string.IsNullOrWhiteSpace(s.Title))
                                s.Title = "Untitled Chat";
                            s.Messages ??= [];
                        }
                        if (string.IsNullOrWhiteSpace(state.ActiveSessionId) ||
                            !state.Sessions.Any(s => string.Equals(s.Id, state.ActiveSessionId, StringComparison.Ordinal)))
                        {
                            state.ActiveSessionId = state.Sessions[0].Id;
                        }
                        return state;
                    }
                }
            }
        }
        catch { }

        var fresh = CreateDefaultSession();
        return new AiChatWorkspaceState
        {
            ActiveSessionId = fresh.Id,
            Sessions = [fresh],
        };
    }

    internal static void Save(string profilePath, AiChatWorkspaceState state)
    {
        var path = FilePathFor(profilePath);
        var dir = Path.GetDirectoryName(path);
        if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);

        // Trim oversized base64 image URIs before disk serialization so ai-chats.json stays fast.
        var serializable = new AiChatWorkspaceState
        {
            ActiveSessionId = state.ActiveSessionId,
            Sessions = state.Sessions.Select(s => new AiChatSession
            {
                Id = s.Id,
                Title = s.Title,
                Pinned = s.Pinned,
                CreatedUtc = s.CreatedUtc,
                UpdatedUtc = s.UpdatedUtc,
                Messages = s.Messages.Select(m => new AiStoredMessage(
                    m.Role,
                    m.Body,
                    m.Timestamp,
                    m.Attachments?.Select(a => a.ImageDataUri is { Length: > MaxPersistedImageUriChars }
                        ? a with { ImageDataUri = null }
                        : a).ToList())).ToList(),
            }).ToList(),
        };

        var json = JsonSerializer.Serialize(serializable, JsonOptions);
        var tmp = path + $".tmp-{Environment.ProcessId}-{Guid.NewGuid():N}";
        File.WriteAllText(tmp, json);
        File.Move(tmp, path, overwrite: true);
    }

    internal static string SuggestTitle(string prompt)
    {
        if (string.IsNullOrWhiteSpace(prompt)) return "New Chat";
        var cleaned = Regex.Replace(prompt, "\"[^\"]+\"", " ");
        cleaned = Regex.Replace(cleaned, @"https?://\S+", " ");
        cleaned = Regex.Replace(cleaned, @"[A-Za-z]:\\[^\r\n\t]+", " ");
        cleaned = Regex.Replace(cleaned, @"\s+", " ").Trim(' ', ':', '-', '.', ',', ';');
        if (cleaned.Length == 0) return "New Chat";
        if (cleaned.Length <= 48) return cleaned;
        var cut = cleaned.LastIndexOf(' ', 48);
        if (cut < 18) cut = 48;
        return cleaned[..cut].TrimEnd() + "…";
    }
}
