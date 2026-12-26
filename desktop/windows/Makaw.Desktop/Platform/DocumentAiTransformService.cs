using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

internal enum DocumentAiAction
{
    WriteFullDocument,
    ContinueWriting,
    FormatAsFullDocument,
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

    internal static bool LooksLikeWritePrompt(string? text)
    {
        var trimmed = (text ?? "").Trim();
        if (trimmed.Length == 0) return true;
        if (trimmed.Contains("makaw-img://", StringComparison.OrdinalIgnoreCase)
            || trimmed.Contains("![", StringComparison.Ordinal)
            || trimmed.Contains("\n## ", StringComparison.Ordinal))
            return false;
        if (trimmed.Length > 3200 || trimmed.Split('\n').Length > 40) return false;
        return PromptVerbRegex().IsMatch(trimmed);
    }

    internal static DocScholarlyPreset? DetectPresetFromText(string? text)
    {
        var t = text ?? "";
        if (Regex.IsMatch(t, @"\bAPA\b", RegexOptions.IgnoreCase)) return DocScholarlyPreset.Apa7th;
        if (Regex.IsMatch(t, @"\bMLA\b", RegexOptions.IgnoreCase)) return DocScholarlyPreset.Mla9;
        if (Regex.IsMatch(t, @"\b(Chicago|Turabian)\b", RegexOptions.IgnoreCase)) return DocScholarlyPreset.Chicago;
        if (Regex.IsMatch(t, @"\bIEEE\b", RegexOptions.IgnoreCase)) return DocScholarlyPreset.Ieee;
        if (Regex.IsMatch(t, @"\b(cover\s+sheet|departmental\s+cover)\b", RegexOptions.IgnoreCase) ||
            (Regex.IsMatch(t, @"\bcover\s+page\b", RegexOptions.IgnoreCase) &&
             Regex.IsMatch(t, @"\b(matric|program\s+year|level|faculty|lecturer|department)\b", RegexOptions.IgnoreCase)))
            return DocScholarlyPreset.UniversityCover;
        return null;
    }

    internal static string BuildDocsProSystemPrompt(DocumentAiAction action, string styleLabel)
    {
        var isApa = styleLabel.Contains("APA", StringComparison.OrdinalIgnoreCase);
        var isMla = styleLabel.Contains("MLA", StringComparison.OrdinalIgnoreCase);
        var isChicago = styleLabel.Contains("Chicago", StringComparison.OrdinalIgnoreCase) || styleLabel.Contains("Turabian", StringComparison.OrdinalIgnoreCase);
        var isIeee = styleLabel.Contains("IEEE", StringComparison.OrdinalIgnoreCase);
        var isUnivCover = styleLabel.Contains("University", StringComparison.OrdinalIgnoreCase) || styleLabel.Contains("Cover Sheet", StringComparison.OrdinalIgnoreCase);

        var styleAddendum =
            isApa
                ? "\n- MANDATORY APA 7th EDITION (STUDENT PAPER) REQUIREMENTS:\n" +
                  "  * Top directives:\n    <!-- makaw-preset: Apa7th -->\n    <!-- makaw-header: -->\n    <!-- makaw-page-numbers: true -->\n    <!-- makaw-different-first-page: false -->\n    (APA 7th Student Papers do NOT include a running head unless explicitly requested — leave makaw-header empty; page numbers appear top-right.)\n" +
                  "  * DEDICATED TITLE PAGE (Page 1): start with `<!-- vspace:3 -->`, bold centered `# Full Paper Title`, blank line, then centered lines (`<!-- align:center -->` before each): Student Name(s), Department & University Affiliation, Course Number & Name, Instructor/Lecturer Name, Assignment Due Date (Month D, YYYY). Then insert `<!-- pagebreak -->`.\n" +
                  "  * PAGE 2+: Repeat centered bold `# Full Paper Title` or `## Abstract` (120-150 words) + body sections (`## Introduction`, `## ...`, `## Conclusion`), including one structured comparison table, one pull quote (`> ...`), and at least one explanatory footnote `[^1]`.\n" +
                  "  * IN-TEXT CITATIONS: Use authentic APA 7th parenthetical `(Author, Year)`, `(Author1 & Author2, Year)`, `(Author1 et al., Year)` and narrative `Author (Year)` citations.\n" +
                  "  * REFERENCES PAGE: Insert `<!-- pagebreak -->`, then `## References`, listing 4-6 alphabetized APA 7th references (hanging indent auto-applied: `Author, A. A. (Year). Title in sentence case. *Journal Title*, *Vol*(Issue), pp–pp. https://doi.org/...`). Place `[^1]: ...` footnote definitions at the very bottom after References."
            : isMla
                ? "\n- MANDATORY MLA 9th EDITION REQUIREMENTS:\n" +
                  "  * Top directives:\n    <!-- makaw-preset: Mla9 -->\n    <!-- makaw-header: AuthorLastName -->\n    <!-- makaw-page-numbers: true -->\n    <!-- makaw-different-first-page: false -->\n    (Replace AuthorLastName with the student's actual surname, e.g. `Edgar`, or `LastName` if unknown.)\n" +
                  "  * FIRST-PAGE HEADER BLOCK (NO separate title page): Flush-left unindented 4-line block at top of page 1 using `<!-- no-indent -->` before EACH line: 1) Student Name, 2) Instructor/Lecturer Name, 3) Course Code & Title, 4) Date (`D Month YYYY`, e.g. `25 December 2026`).\n" +
                  "  * Immediately below the 4-line block, output centered plain (non-bold) Title Case `# Paper Title` (do NOT put `**` bold around the title and do NOT insert a pagebreak before the body).\n" +
                  "  * IN-TEXT CITATIONS: Use MLA 9th author–page format without commas or 'p.' (`(Smith 42)`, `(Doe and Smith 18)`, or narrative `As Smith observes (42)`).\n" +
                  "  * WORKS CITED PAGE: Insert `<!-- pagebreak -->`, then `## Works Cited` with alphabetized MLA 9th entries (`Last, First. \"Article Title.\" *Journal Name*, vol. X, no. Y, Year, pp. 1–10.`). Put any footnote defs `[^1]: ...` at the very bottom."
            : isChicago
                ? "\n- MANDATORY CHICAGO / TURABIAN (NOTES & BIBLIOGRAPHY) REQUIREMENTS:\n" +
                  "  * Top directives:\n    <!-- makaw-preset: Chicago -->\n    <!-- makaw-header: -->\n    <!-- makaw-page-numbers: true -->\n    <!-- makaw-different-first-page: true -->\n    (Title page is unnumbered.)\n" +
                  "  * DEDICATED TITLE PAGE (Page 1): `<!-- vspace:4 -->`, centered `# Full Paper Title` (upper third), `<!-- vspace:5 -->`, then centered lines (`<!-- align:center -->` before each): Student Name, Course Code & Title, Department & University, Lecturer/Instructor Name (if provided), Submission Date (`Month D, YYYY`) in lower third, then `<!-- pagebreak -->`.\n" +
                  "  * CITATIONS & NOTES: Cite sources in the body using superscript numbered footnotes `[^1]`, `[^2]`, `[^3]` with full Chicago footnote citations (`[^1]: First Last, *Book Title* (City: Publisher, Year), 42.` or `[^2]: First Last, \"Article Title,\" *Journal Name* 14, no. 2 (Year): 112.`) at the very bottom of the file.\n" +
                  "  * BIBLIOGRAPHY PAGE: Insert `<!-- pagebreak -->`, then `## Bibliography` with alphabetized Chicago bibliography entries (`Last, First. *Book Title*. City: Publisher, Year.`). Place `[^1]: ...` definitions at the very bottom after Bibliography."
            : isUnivCover
                ? "\n- MANDATORY UNIVERSITY / DEPARTMENTAL COVER SHEET (LOCAL COURSEWORK) REQUIREMENTS:\n" +
                  "  * Top directives:\n    <!-- makaw-preset: UniversityCover -->\n    <!-- makaw-header: -->\n    <!-- makaw-page-numbers: true -->\n    <!-- makaw-different-first-page: true -->\n    (Cover sheet is unnumbered; uniform typography with consistent centered alignment — NEVER use decorative ASCII boxes or mixed fonts.)\n" +
                  "  * DEDICATED COVER SHEET (Page 1, 7-10 uniform centered lines): Use `<!-- align:center -->` before each line in exact order (only include Matric/Program/Year lines when provided or standard): INSTITUTION / UNIVERSITY NAME, Faculty / Program (if given), Department, Level / Program Year (if given), Course Code & Title, `<!-- vspace:2 -->`, `# Topic / Assignment Title`, `<!-- vspace:2 -->`, `Student Name: ...`, Matric / Student ID (if given), `Lecturer: ...`, Submission Date (`Month D, YYYY`). Then insert `<!-- pagebreak -->`.\n" +
                  "  * PAGE 2+: Structured academic sections (`## Introduction` / `## Analysis` / `## Conclusion`), Markdown table, pull quote, consistent APA 7th in-text citations `(Author, Year)`, `<!-- pagebreak -->`, and alphabetized `## References`."
            : isIeee
                ? "\n- MANDATORY IEEE TWO-COLUMN TECHNICAL PAPER REQUIREMENTS:\n" +
                  "  * Top directives:\n    <!-- makaw-preset: Ieee -->\n    <!-- makaw-header: -->\n    <!-- makaw-page-numbers: false -->\n    <!-- makaw-different-first-page: true -->\n" +
                  "  * Opening header (NO separate title page): centered `# Paper Title`, centered Student Name + Department & University, `*Abstract*—...`, `*Index Terms*—...`.\n" +
                  "  * Sections with Roman numerals (`## I. Introduction`, `## II. System Architecture`), bracketed numeric in-text citations `[1]`, `[2]`, and `## References` formatted `[1] A. B. Author, \"Title,\" *Journal*, vol. X, no. Y, pp. 1–10, Year.`."
            : "";

        const string formatSpec =
            "You author rich, cleanly editable documents natively for Makaw Docs Pro:\n" +
            "- Put page layout directives ONLY on the first lines:\n" +
            "  <!-- makaw-preset: Standard|Apa7th|Mla9|Chicago|Ieee|UniversityCover -->\n" +
            "  <!-- makaw-header: HEADER TEXT OR BLANK -->\n" +
            "  <!-- makaw-footer: Author or Subtitle -->\n" +
            "  <!-- makaw-page-numbers: true|false -->\n" +
            "  <!-- makaw-different-first-page: true|false -->\n" +
            "- METADATA FIDELITY (CRITICAL): Whenever the user gives metadata fields (Topic, Name/Student, Matric/ID, Department, Program, Program Year/Level, University/Institution, Course, Lecturer/Instructor, Date), place EVERY supplied field verbatim into the exact style-appropriate Title Page or Opening Header Block. NEVER replace supplied values with `[Placeholder]` brackets. If a field such as Topic or Course is empty/`[]`, generate a concrete scholarly Topic/Course appropriate to the supplied Department & context rather than leaving `[]` or `[Topic]`.\n" +
            "- Alignment & vertical spacing directives on cover/title lines (always followed on the next line by text): `<!-- align:center -->`, `<!-- no-indent -->`, `<!-- vspace:N -->` (1-5 blank lines), and `<!-- pagebreak -->`.\n" +
            "- Structured headings: ## Major Section and ### Subsection\n" +
            "- Rich inline formatting: **bold**, *italic*, <u>underline</u>, `inline code`, [Link Label](https://example.org)\n" +
            "- Pull quote / thesis callout: > Key insight quote\n" +
            "- Structured Markdown comparison table (| Column | Column | with | --- | --- | separator) for evidence or summary\n" +
            "- Math equations: render ALL equations cleanly in 2D LaTeX syntax using inline `$x^2 + (y - 2)^2 = 1$` or display `$$x = \\pm\\sqrt{1 - (y - 2)^2}$$`\n" +
            "- Chemistry / Metabolic reactions: use `$\\ce{...}$` inside math delimiters when writing biochemical equations\n" +
            "- Graphs, Coordinate Plots & Diagrams: whenever a prompt asks for a 'Graphical Representation', plot, chart, or visual diagram, embed a clean self-contained ` ```svg ` fenced block with `<svg viewBox=\"0 0 460 360\" xmlns=\"http://www.w3.org/2000/svg\">`, `<title>Caption</title>`, white background, grid lines, labeled axes, and plotted shapes\n" +
            "- Embedded Figures Preservation: whenever the source text or attached file contains existing embedded figures like `![Caption](makaw-img://key)`, KEEP those exact `![Caption](makaw-img://key)` lines verbatim inside their matching sections (never remove, rename, omit, or invent `makaw-img://` keys)\n" +
            "- Digital Logic & Truth Tables: for computer systems or digital logic assignments, format truth tables as crisp Markdown tables\n" +
            "- Fenced code blocks (e.g., ```java ... ```) when programming examples are requested\n" +
            "- Real inline footnotes [^1], [^2] in the body with matching [^1]: Note text definitions at the very bottom\n" +
            "- ASSIGNMENT FIDELITY: Write as the direct student submission, respect requested word counts, and maintain proper in-text citations + matching References / Works Cited / Bibliography.\n" +
            "- COMPLETION BUDGET: Unless the prompt explicitly asks for a longer length, target 750–1,150 words so every required section—including Conclusion and the full References / Works Cited / Bibliography—finishes cleanly without hitting output token limits.\n" +
            "- Do NOT wrap the whole response in ```markdown code fences, and do NOT include conversational preamble. Output ONLY the finished document.";

        return action switch
        {
            DocumentAiAction.WriteFullDocument =>
                $"You are an expert academic writer inside Makaw Docs Pro (Target style: {styleLabel}). Write a complete, publication-ready, deeply argued full-length essay/document on the user's topic.{styleAddendum}\n\n{formatSpec}",
            DocumentAiAction.ContinueWriting =>
                $"You are continuing an existing Makaw Docs Pro document (Target style: {styleLabel}). Seamlessly write the next structured sections matching the document's tone, depth, headings (## / ###), citations, tables, blockquotes, and footnotes. Output ONLY the new continuation markup.\n\n{formatSpec}",
            DocumentAiAction.FormatAsFullDocument =>
                $"You are transforming a draft into a complete, richly structured Makaw Docs Pro document (Target style: {styleLabel}).{styleAddendum}\n\n{formatSpec}",
            DocumentAiAction.Summarize =>
                "Summarize the following document into clean structured Markdown sections with concise key bullet points, preserving key facts, figures, tables, and citations. Output ONLY the summary content.",
            DocumentAiAction.Shorten =>
                "Tighten and shorten the following text to remove redundancy while keeping every factual point, Markdown heading, table, citation, footnote marker, and LaTeX math intact. Output ONLY the revised text.",
            DocumentAiAction.Humanize =>
                "Rewrite the following text into clear, natural, engaging prose while preserving factual accuracy, headings, tables, citations, footnotes, and math. Output ONLY the revised text.",
            DocumentAiAction.Proofread =>
                "Proofread and correct grammar, punctuation, spelling, duplicated words, and capitalization while keeping all Docs Pro Markdown structure intact. Output ONLY the corrected text.",
            _ => "Write clearly using Makaw Docs Pro Markdown format.",
        };
    }

    internal static async Task<DocumentAiTransformResult> TransformWithProvidersAsync(
        AiChatService chatService,
        AiProviderConfig? aiConfig,
        DocumentAiAction action,
        string sourceOrPrompt,
        string styleLabel,
        Action<string>? onDelta,
        Action<AiProviderEntry, string, string>? onSwitching,
        CancellationToken ct)
    {
        var input = (sourceOrPrompt ?? "").Trim();
        if (input.Length == 0 && action is not DocumentAiAction.WriteFullDocument)
        {
            return new DocumentAiTransformResult(false, "Empty", "", "Provide a topic prompt or text in the document first.");
        }

        var isExplicitStyle = !string.IsNullOrWhiteSpace(styleLabel) &&
                              !styleLabel.StartsWith("Standard", StringComparison.OrdinalIgnoreCase) &&
                              !styleLabel.StartsWith("Executive", StringComparison.OrdinalIgnoreCase);

        var effectiveStyle = isExplicitStyle
            ? styleLabel
            : (DetectPresetFromText(input) switch
            {
                DocScholarlyPreset.Apa7th => "APA 7th Edition (Student Title Page & References)",
                DocScholarlyPreset.Mla9 => "MLA 9th Edition (First-Page Header & Works Cited)",
                DocScholarlyPreset.Chicago => "Chicago Style (Title Page, Notes & Bibliography)",
                DocScholarlyPreset.Ieee => "IEEE Academic Style (Two-Column & References)",
                DocScholarlyPreset.UniversityCover => "University / Departmental Cover Sheet",
                _ => styleLabel,
            });

        if (aiConfig?.Active is { } active)
        {
            var userMessage = action switch
            {
                DocumentAiAction.WriteFullDocument => string.IsNullOrEmpty(input)
                    ? "Write a comprehensive, well-structured essay demonstrating full Makaw Docs Pro formatting."
                    : input,
                DocumentAiAction.ContinueWriting => $"Continue writing and expand this document seamlessly:\n\n{input}",
                DocumentAiAction.FormatAsFullDocument => $"Transform and expand this draft into a full-format Docs Pro document:\n\n{input}",
                _ => input,
            };

            if (action is DocumentAiAction.WriteFullDocument or DocumentAiAction.FormatAsFullDocument &&
                Regex.IsMatch(input, @"\b(graphical representation|plot|graph|diagram|chart|sketch)\b", RegexOptions.IgnoreCase) &&
                !input.Contains("makaw-img://", StringComparison.OrdinalIgnoreCase))
            {
                userMessage += "\n\n[Visual requirement: Include a clean self-contained ```svg fenced vector coordinate plot or diagram (<svg viewBox=\"0 0 460 360\" xmlns=\"http://www.w3.org/2000/svg\"> with <title>, white background, grid lines, labeled axes, and plotted curves/points). Do not use ASCII art.]";
            }

            try
            {
                var minChars = action is DocumentAiAction.WriteFullDocument or DocumentAiAction.FormatAsFullDocument ? 450 : 0;
                var autoContinue = action is DocumentAiAction.WriteFullDocument or DocumentAiAction.FormatAsFullDocument;
                var res = await chatService.StreamWithAutoFailoverAsync(
                    aiConfig,
                    active,
                    [
                        new AiChatMessage("system", BuildDocsProSystemPrompt(action, effectiveStyle)),
                        new AiChatMessage("user", userMessage),
                    ],
                    chunk => onDelta?.Invoke(chunk),
                    onSwitching,
                    ct,
                    timeout: TimeSpan.FromSeconds(75),
                    minResponseChars: minChars,
                    autoContinueOnLength: autoContinue);
                if (!string.IsNullOrWhiteSpace(res.Text))
                {
                    var badge = res.Switched
                        ? $"Auto-switched → {res.UsedProvider.Name} · {res.UsedModel}"
                        : $"{res.UsedProvider.Name} · {res.UsedModel}";
                    return new DocumentAiTransformResult(
                        UsedRemoteEndpoint: true,
                        ModeBadge: badge,
                        OutputText: res.Text,
                        Notes: res.Switched
                            ? $"Generated using failover model {res.UsedModel} on {res.UsedProvider.Name}."
                            : $"Generated live via {res.UsedProvider.Name} ({res.UsedModel}).");
                }
            }
            catch (OperationCanceledException) when (ct.IsCancellationRequested)
            {
                throw;
            }
            catch (Exception ex) when (ex is HttpRequestException or InvalidOperationException or TaskCanceledException)
            {
                if (action is DocumentAiAction.WriteFullDocument or DocumentAiAction.ContinueWriting or DocumentAiAction.FormatAsFullDocument)
                {
                    return new DocumentAiTransformResult(
                        false,
                        "Provider Error",
                        "",
                        $"No AI provider could generate text ({ex.Message}). Open Makaw AI (Ctrl+Alt+A) → Providers… to check keys.");
                }
            }
        }

        if (action is DocumentAiAction.WriteFullDocument or DocumentAiAction.ContinueWriting or DocumentAiAction.FormatAsFullDocument)
        {
            return new DocumentAiTransformResult(
                false,
                "No AI Key",
                "",
                "Configure a free-tier API key (Groq, Gemini, OpenRouter) or local Ollama under Makaw AI → Providers….");
        }

        return RunOfflineTransform(action, input);
    }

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
        _ => new DocumentAiTransformResult(false, "Offline Fallback", sourceText, "Open Makaw AI → Providers… for generative writing."),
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

    [GeneratedRegex(@"\b(write|draft|create|compose|generate|outline|essay|report|article|proposal|letter|memo|paper|story|blog|give an example|discussion assignment|discussion forum|learning journal|consider the equation|graphical representation|at least \d+ words|not more than \d+ words|include citations)\b", RegexOptions.IgnoreCase)]
    private static partial Regex PromptVerbRegex();
}
