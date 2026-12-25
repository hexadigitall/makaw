using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Makaw.Desktop.Platform;

internal enum DocumentAiAction
{
    Summarize,
    Shorten,
    Humanize,
    Proofread
}

internal sealed record DocumentAiTransformResult(
    bool UsedRemoteEndpoint,
    string ModeBadge,
    string OutputText,
    string Notes);

internal static partial class DocumentAiTransformService
{
    private static readonly HttpClient SharedHttp = new() { Timeout = TimeSpan.FromSeconds(30) };

    private static readonly HashSet<string> StopWords = new(StringComparer.OrdinalIgnoreCase)
    {
        "the", "and", "for", "that", "this", "with", "from", "into", "were", "was", "are", "have", "has",
        "had", "but", "not", "you", "your", "can", "will", "would", "could", "should", "they", "their",
        "there", "what", "when", "where", "which", "while", "about", "than", "then", "also", "been",
        "more", "most", "some", "such", "only", "over", "very", "each", "other", "between", "through",
    };

    internal static async Task<DocumentAiTransformResult> TransformAsync(
        DocumentAiAction action,
        string sourceText,
        string? endpointUrl,
        string? model,
        string? apiKey,
        CancellationToken ct,
        HttpClient? httpOverride = null)
    {
        var input = (sourceText ?? "").Trim();
        if (input.Length == 0)
        {
            return new DocumentAiTransformResult(false, "Empty", "", "No text selected or in document.");
        }

        if (!string.IsNullOrWhiteSpace(endpointUrl) &&
            Uri.TryCreate(endpointUrl.Trim(), UriKind.Absolute, out var uri) &&
            (uri.Scheme == "http" || uri.Scheme == "https"))
        {
            var remote = await TryRemoteTransformAsync(action, input, uri, model, apiKey, ct, httpOverride ?? SharedHttp);
            if (remote is not null)
            {
                return remote;
            }
        }

        return RunOfflineTransform(action, input);
    }

    private static async Task<DocumentAiTransformResult?> TryRemoteTransformAsync(
        DocumentAiAction action,
        string sourceText,
        Uri uri,
        string? model,
        string? apiKey,
        CancellationToken ct,
        HttpClient http)
    {
        try
        {
            var instruction = action switch
            {
                DocumentAiAction.Summarize => "Summarize the following document text into concise bullet points preserving key facts, figures, and technical terms.",
                DocumentAiAction.Shorten => "Tighten and shorten the following text to remove redundancy while keeping every factual point, citation, Markdown heading, and LaTeX math expression intact.",
                DocumentAiAction.Humanize => "Rewrite the following text into clear, natural, engaging prose while preserving factual accuracy, headings, citations, and math.",
                DocumentAiAction.Proofread => "Proofread and correct grammar, punctuation, spelling, duplicated words, and capitalization in the following text. Return the corrected text directly.",
                _ => "Improve the following text.",
            };

            // Unified chat path (AiChatService) — legacy endpoint params are
            // mapped onto a synthetic provider entry; no parallel HTTP stack.
            var isOllamaNative = uri.AbsolutePath.EndsWith("/api/chat", StringComparison.OrdinalIgnoreCase) &&
                                 !uri.AbsolutePath.Contains("/v1/", StringComparison.OrdinalIgnoreCase);
            var entry = new AiProviderEntry
            {
                Name = "Legacy endpoint",
                Kind = isOllamaNative ? AiProviderKinds.Ollama : AiProviderKinds.OpenAiCompatible,
                BaseUrl = isOllamaNative ? uri.GetLeftPart(UriPartial.Authority) : uri.ToString(),
                ApiKey = apiKey ?? "",
                Model = string.IsNullOrWhiteSpace(model) ? "llama3.2" : model.Trim(),
                Enabled = true,
            };
            var service = new AiChatService(http);
            var output = await service.CompleteAsync(entry,
            [
                new AiChatMessage("system", "You are a precise technical and academic writing assistant inside Makaw."),
                new AiChatMessage("user", $"{instruction}\n\n---\n{sourceText}"),
            ], ct, TimeSpan.FromSeconds(20));
            if (output.Length > 0)
            {
                return new DocumentAiTransformResult(
                    UsedRemoteEndpoint: true,
                    ModeBadge: $"Remote AI ({uri.Host})",
                    OutputText: output,
                    Notes: $"Transformed via configured endpoint ({entry.Model}).");
            }
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            throw;
        }
        catch
        {
            // Fall back cleanly to deterministic offline transform below.
        }
        return null;
    }

    internal static DocumentAiTransformResult RunOfflineTransform(DocumentAiAction action, string sourceText) => action switch
    {
        DocumentAiAction.Summarize => OfflineSummarize(sourceText),
        DocumentAiAction.Shorten => OfflineShorten(sourceText),
        DocumentAiAction.Humanize => OfflineHumanize(sourceText),
        DocumentAiAction.Proofread => OfflineProofread(sourceText),
        _ => new DocumentAiTransformResult(false, "Offline Fallback", sourceText, ""),
    };

    private static DocumentAiTransformResult OfflineSummarize(string text)
    {
        var sentences = SentenceSplitRegex().Split(Regex.Replace(text, @"\s+", " ").Trim())
            .Select(s => s.Trim())
            .Where(s => s.Length >= 15)
            .ToArray();

        if (sentences.Length == 0)
        {
            return new DocumentAiTransformResult(
                false,
                "Offline Fallback",
                $"[Offline Extractive Summary]\n• {text}",
                "Text too short for sentence ranking.");
        }

        var freq = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
        foreach (Match m in WordRegex().Matches(text))
        {
            var w = m.Value;
            if (w.Length < 4 || StopWords.Contains(w)) continue;
            freq[w] = freq.GetValueOrDefault(w) + 1;
        }

        var scored = sentences
            .Select((s, idx) =>
            {
                double score = idx == 0 ? 3.0 : 0.0;
                if (s.StartsWith('#')) score += 2.0;
                foreach (Match m in WordRegex().Matches(s))
                {
                    score += freq.GetValueOrDefault(m.Value);
                }
                var norm = score / Math.Sqrt(Math.Max(1, s.Split(' ').Length));
                return (Sentence: s, Index: idx, Score: norm);
            })
            .OrderByDescending(x => x.Score)
            .Take(Math.Min(5, sentences.Length))
            .OrderBy(x => x.Index)
            .Select(x => "• " + x.Sentence.TrimStart('#', ' '))
            .ToArray();

        return new DocumentAiTransformResult(
            false,
            "Offline Fallback",
            "[Offline Extractive Summary]\n" + string.Join("\n", scored),
            $"Extracted {scored.Length} key sentence(s) locally (configure Endpoint for generative AI).");
    }

    private static DocumentAiTransformResult OfflineShorten(string text)
    {
        var replacements = new (string Pattern, string Replace)[]
        {
            (@"\bin order to\b", "to"),
            (@"\bdue to the fact that\b", "because"),
            (@"\bat this point in time\b", "now"),
            (@"\bin the event that\b", "if"),
            (@"\bfor the purpose of\b", "for"),
            (@"\bhas the ability to\b", "can"),
            (@"\bit is important to note that\s*", ""),
            (@"\bthat being said,\s*", ""),
            (@"\ba large number of\b", "many"),
            (@"\bin close proximity to\b", "near"),
        };

        var cur = text;
        var edits = 0;
        foreach (var (pat, rep) in replacements)
        {
            var next = Regex.Replace(cur, pat, rep, RegexOptions.IgnoreCase);
            if (!string.Equals(next, cur, StringComparison.Ordinal)) edits++;
            cur = next;
        }
        cur = Regex.Replace(cur, @"[ \t]{2,}", " ").Trim();

        return new DocumentAiTransformResult(
            false,
            "Offline Fallback",
            cur,
            $"Tightened phrasing locally ({edits} verbose construct(s) simplified).");
    }

    private static DocumentAiTransformResult OfflineHumanize(string text)
    {
        var replacements = new (string Pattern, string Replace)[]
        {
            (@"\butilize\b", "use"),
            (@"\butilizes\b", "uses"),
            (@"\butilizing\b", "using"),
            (@"\bcommence\b", "start"),
            (@"\bsubsequently\b", "then"),
            (@"\bapproximately\b", "about"),
            (@"\bconsequently\b", "so"),
            (@"\bfurthermore,\s*", "Also, "),
            (@"\bmoreover,\s*", "Besides, "),
            (@"\bascertain\b", "find out"),
        };

        var cur = text;
        var changes = 0;
        foreach (var (pat, rep) in replacements)
        {
            var next = Regex.Replace(cur, pat, m =>
            {
                if (m.Value.Length > 0 && char.IsUpper(m.Value[0]) && rep.Length > 0)
                    return char.ToUpperInvariant(rep[0]) + rep[1..];
                return rep;
            }, RegexOptions.IgnoreCase);
            if (!string.Equals(next, cur, StringComparison.Ordinal)) changes++;
            cur = next;
        }

        return new DocumentAiTransformResult(
            false,
            "Offline Fallback",
            cur,
            $"Softened formal phrasing locally ({changes} replacement rule(s) applied).");
    }

    private static DocumentAiTransformResult OfflineProofread(string text)
    {
        var fixes = 0;
        var cur = text;

        var dedup = DuplicateWordRegex().Replace(cur, m => { fixes++; return m.Groups[1].Value; });
        cur = dedup;

        var spacedPunct = Regex.Replace(cur, @"[ \t]+([,;:.!?])", m => { fixes++; return m.Groups[1].Value; });
        cur = spacedPunct;

        var multiSpace = Regex.Replace(cur, @"[ \t]{2,}", m => { fixes++; return " "; });
        cur = multiSpace;

        cur = SentenceStartLowerRegex().Replace(cur, m =>
        {
            fixes++;
            return m.Groups[1].Value + char.ToUpperInvariant(m.Groups[2].Value[0]);
        });

        return new DocumentAiTransformResult(
            false,
            "Offline Fallback",
            cur,
            $"Proofread notes: {fixes} spacing/duplicate/capitalization fix(es) applied locally.");
    }

    [GeneratedRegex(@"(?<=[.!?])\s+")]
    private static partial Regex SentenceSplitRegex();

    [GeneratedRegex(@"[A-Za-z0-9']+")]
    private static partial Regex WordRegex();

    [GeneratedRegex(@"\b([A-Za-z]+)\s+\1\b", RegexOptions.IgnoreCase)]
    private static partial Regex DuplicateWordRegex();

    [GeneratedRegex(@"(^|[.!?]\s+)([a-z])")]
    private static partial Regex SentenceStartLowerRegex();
}
