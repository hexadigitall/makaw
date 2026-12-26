using System.Text.RegularExpressions;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

internal enum AiAssistantMode
{
    Auto,
    Academic,
    Code,
    Data,
    Slides,
    MathLatex,
    Vision,
}

internal enum AiContentKind
{
    Empty,
    Document,
    TableData,
    SlideDeck,
    Code,
    ShellScript,
    MathLatex,
    SvgDiagram,
    ImageVision,
}

internal enum AiWorkspaceTarget
{
    Docs,
    Sheets,
    Slides,
    Latex,
    Anvil,
}

internal sealed record AiSmartToolAction(
    string Id,
    string Label,
    string Tooltip,
    string Prompt,
    bool ImmediateSend,
    AiAssistantMode? SwitchMode = null);

internal sealed record AiContentAnalysis(
    AiContentKind PrimaryKind,
    string BadgeText,
    string? DetectedCodeLang,
    IReadOnlyList<AiWorkspaceTarget> RelevantTargets,
    IReadOnlyList<AiSmartToolAction> SmartTools);

/// <summary>
/// Deterministic content classifier and context-aware action planner for Makaw AI Studio.
/// Determines the primary nature of the active reply/attachments, ranks relevant studio
/// destinations, and surfaces tailored 1-click follow-up transformations.
/// </summary>
internal static partial class AiContentRelevanceService
{
    [GeneratedRegex(@"```([A-Za-z0-9_+#.-]*)[ \t]*\r?\n", RegexOptions.Compiled)]
    private static partial Regex FencedLangRegex();

    [GeneratedRegex(@"(?m)^\|.+\|\s*$", RegexOptions.Compiled)]
    private static partial Regex PipeRowRegex();

    [GeneratedRegex(@"(?im)^\s*(?:#{1,3}\s*)?slide\s+\d+\b", RegexOptions.Compiled)]
    private static partial Regex SlideHeadingRegex();

    [GeneratedRegex(@"(?m)^---\s*$", RegexOptions.Compiled)]
    private static partial Regex HrRuleRegex();

    [GeneratedRegex(@"(?s)\$\$[\s\S]+?\$\$|\\begin\{(?:equation|align|matrix|bmatrix|pmatrix|theorem|proof)\}", RegexOptions.Compiled)]
    private static partial Regex MathBlockRegex();

    internal static string BuildModeInstruction(AiAssistantMode mode) => mode switch
    {
        AiAssistantMode.Academic =>
            "\n\n[ACTIVE SPECIALIZATION: ACADEMIC & DOCS PRO] Structure output as publication-ready academic prose with APA 7th / MLA / Chicago citations and a References section where scholarly sources apply, clear section headings, and clean editable Markdown.",
        AiAssistantMode.Code =>
            "\n\n[ACTIVE SPECIALIZATION: CODE & ANVIL IDE] Prioritize clean, runnable, modular code in syntax-tagged fenced blocks (```python, ```csharp, ```bash, etc.) with concise complexity notes, edge-case handling, and direct terminal commands.",
        AiAssistantMode.Data =>
            "\n\n[ACTIVE SPECIALIZATION: DATA & SHEETS MODELING] Present datasets and financial/analytical models as clean GFM pipe tables (| Col | Col |) with explicit Excel formulas (=SUM(...), =AVERAGE(...), =IF(...), =VLOOKUP(...)) ready to open directly in Makaw Sheets.",
        AiAssistantMode.Slides =>
            "\n\n[ACTIVE SPECIALIZATION: PRESENTATION DECK] Format output as a structured presentation deck using `## Slide 1: Title`, `## Slide 2: Title`, concise scannable bullets (max 4 per slide), **Speaker Notes:** under each slide, and clear visual callouts.",
        AiAssistantMode.MathLatex =>
            "\n\n[ACTIVE SPECIALIZATION: MATH & LATEX WORKBENCH] Present rigorous step-by-step proofs and derivations using clean TeX math ($...$, $$...$$) or a complete compilable \\documentclass document ready for Makaw LaTeX Workbench.",
        AiAssistantMode.Vision =>
            "\n\n[ACTIVE SPECIALIZATION: IRIS PHOTO & VISUAL ANALYSIS] Analyze lighting, exposure histogram balance, color harmony, sharpness, composition, OCR text, and give concrete non-destructive adjustment recommendations.",
        _ => "",
    };

    internal static AiContentAnalysis Analyze(
        string? lastReply,
        IReadOnlyList<AiAttachmentRecord>? attachments,
        string activeWorkspaceHint,
        AiAssistantMode mode)
    {
        var hasAttachments = attachments is { Count: > 0 };
        var hasImageAttach = hasAttachments && attachments!.Any(a =>
            string.Equals(a.Kind, "image", StringComparison.OrdinalIgnoreCase) ||
            !string.IsNullOrWhiteSpace(a.ImageDataUri));
        var hasRepoAttach = hasAttachments && attachments!.Any(a =>
            string.Equals(a.Kind, "repo", StringComparison.OrdinalIgnoreCase));

        if (string.IsNullOrWhiteSpace(lastReply))
        {
            return BuildEmptyAnalysis(hasImageAttach, hasRepoAttach, hasAttachments, activeWorkspaceHint, mode);
        }

        var text = lastReply.Trim();
        var langMatches = FencedLangRegex().Matches(text);
        var hasCodeBlock = langMatches.Count > 0;
        var rawLang = hasCodeBlock ? langMatches[0].Groups[1].Value.Trim().ToLowerInvariant() : null;
        if (string.IsNullOrWhiteSpace(rawLang)) rawLang = null;

        var isSvg = string.Equals(rawLang, "svg", StringComparison.OrdinalIgnoreCase) ||
                    text.Contains("<svg", StringComparison.OrdinalIgnoreCase);
        var isShell = rawLang is "bash" or "sh" or "shell" or "zsh" or "powershell" or "ps1" or "pwsh" or "cmd" or "bat";
        var isLatexBlock = rawLang is "latex" or "tex" ||
                           text.Contains(@"\documentclass", StringComparison.Ordinal);
        var pipeRows = PipeRowRegex().Matches(text).Count;
        var hasTable = pipeRows >= 2 ||
                       Regex.IsMatch(text, @"(?m)^(?:SUM|AVERAGE|IF|VLOOKUP)|=\s*(?:SUM|AVERAGE|IF|COUNTIF)\s*\(", RegexOptions.IgnoreCase);
        var slideHeadings = SlideHeadingRegex().Matches(text).Count;
        var hrCount = HrRuleRegex().Matches(text).Count;
        var hasSlides = slideHeadings >= 2 ||
                        (text.Contains("Speaker Notes", StringComparison.OrdinalIgnoreCase) && hrCount >= 2);
        var hasMath = isLatexBlock || MathBlockRegex().IsMatch(text);
        var isCodePrimary = (hasCodeBlock && !isSvg && !isLatexBlock) || isShell;

        var primaryKind = AiContentKind.Document;
        string badgeText;

        if (isShell)
        {
            primaryKind = AiContentKind.ShellScript;
            badgeText = $"Shell · {(rawLang ?? "bash").ToUpperInvariant()}";
        }
        else if (isLatexBlock || (hasMath && !isCodePrimary && !hasSlides && !hasTable))
        {
            primaryKind = AiContentKind.MathLatex;
            badgeText = "Math & TeX";
        }
        else if (hasSlides)
        {
            primaryKind = AiContentKind.SlideDeck;
            badgeText = slideHeadings >= 2 ? $"Slide Deck ({slideHeadings})" : "Presentation";
        }
        else if (hasTable && (!isCodePrimary || text.IndexOf('|') < text.IndexOf("```", StringComparison.Ordinal)))
        {
            primaryKind = AiContentKind.TableData;
            badgeText = "Data & Formulas";
        }
        else if (isCodePrimary)
        {
            primaryKind = AiContentKind.Code;
            badgeText = string.IsNullOrEmpty(rawLang) ? "Code Snippet" : $"Code · {rawLang.ToUpperInvariant()}";
        }
        else if (isSvg && text.Length < 2500)
        {
            primaryKind = AiContentKind.SvgDiagram;
            badgeText = "Vector Diagram";
        }
        else if (hasImageAttach || activeWorkspaceHint == "iris")
        {
            primaryKind = AiContentKind.ImageVision;
            badgeText = "Vision Critique";
        }
        else
        {
            primaryKind = AiContentKind.Document;
            badgeText = mode == AiAssistantMode.Academic ? "Academic Draft" : "Document";
        }

        // Rank relevant workspace destinations without showing irrelevant clutter
        var targets = new List<AiWorkspaceTarget>(3);
        switch (primaryKind)
        {
            case AiContentKind.ShellScript:
                targets.Add(AiWorkspaceTarget.Anvil);
                targets.Add(AiWorkspaceTarget.Docs);
                break;
            case AiContentKind.Code:
                targets.Add(AiWorkspaceTarget.Anvil);
                if (hasTable) targets.Add(AiWorkspaceTarget.Sheets);
                targets.Add(AiWorkspaceTarget.Docs);
                break;
            case AiContentKind.TableData:
                targets.Add(AiWorkspaceTarget.Sheets);
                if (isCodePrimary) targets.Add(AiWorkspaceTarget.Anvil);
                targets.Add(AiWorkspaceTarget.Docs);
                break;
            case AiContentKind.SlideDeck:
                targets.Add(AiWorkspaceTarget.Slides);
                targets.Add(AiWorkspaceTarget.Docs);
                break;
            case AiContentKind.MathLatex:
                targets.Add(AiWorkspaceTarget.Latex);
                targets.Add(AiWorkspaceTarget.Docs);
                break;
            case AiContentKind.SvgDiagram:
            case AiContentKind.ImageVision:
                targets.Add(AiWorkspaceTarget.Docs);
                targets.Add(AiWorkspaceTarget.Slides);
                break;
            case AiContentKind.Document:
            default:
                targets.Add(AiWorkspaceTarget.Docs);
                if (hasTable) targets.Add(AiWorkspaceTarget.Sheets);
                if (hasMath) targets.Add(AiWorkspaceTarget.Latex);
                break;
        }

        var smartTools = BuildFollowupTools(primaryKind, rawLang);
        return new AiContentAnalysis(primaryKind, badgeText, rawLang, targets, smartTools);
    }

    private static AiContentAnalysis BuildEmptyAnalysis(
        bool hasImageAttach,
        bool hasRepoAttach,
        bool hasAnyAttach,
        string activeWorkspaceHint,
        AiAssistantMode mode)
    {
        if (hasImageAttach || activeWorkspaceHint == "iris")
        {
            return new AiContentAnalysis(
                AiContentKind.Empty,
                hasImageAttach ? "Photo Attached · Ready" : "Iris Context · Ready",
                null,
                [],
                [
                    new("vision_critique", "Color & Histogram Critique", "Critique exposure, tone curve, color harmony, and composition", "Provide a technical critique of this photo's exposure, histogram balance, color harmony, and sharpness.", true),
                    new("vision_retouch", "Non-Destructive Retouch Plan", "Get exact Iris slider values (Exposure, Contrast, Warmth, Clarity)", "Recommend exact non-destructive adjustment slider targets (Exposure, Highlights, Shadows, Contrast, Vibrance, Warmth, Sharpen, Vignette) for this photo.", true),
                    new("vision_ocr", "Transcribe Visible Text", "Extract clean readable text from labels, slides, or charts", "Extract and organize all visible text, numbers, and labels from this image accurately.", true),
                    new("vision_alt", "Accessible Alt-Text", "Generate concise & detailed accessibility descriptions", "Write both a concise 1-sentence alt-text and a detailed visual description for this image.", true),
                ]);
        }

        if (hasRepoAttach || activeWorkspaceHint == "anvil")
        {
            return new AiContentAnalysis(
                AiContentKind.Empty,
                hasRepoAttach ? "Repo Context · Ready" : "Anvil IDE · Ready",
                null,
                [],
                [
                    new("anvil_debug", "Find Bugs & Fix", "Inspect active file / terminal error and output complete fix", "Inspect the active code and recent terminal output, identify root causes, and output a clean corrected implementation.", true),
                    new("anvil_tests", "Generate Unit Tests", "Write deterministic unit tests covering edge cases", "Write comprehensive unit tests covering normal behavior, boundary inputs, and error conditions for the active file.", true),
                    new("anvil_explain", "Explain Architecture", "Summarize control flow, complexity, and dependencies", "Explain how this code works step by step, including time/space complexity and key edge cases.", true),
                    new("anvil_script", "Write CLI / Bash Script", "Draft a clean script runnable in Makaw Terminal", "Write a well-structured CLI / Bash script for: ", false),
                ]);
        }

        if (hasAnyAttach)
        {
            return new AiContentAnalysis(
                AiContentKind.Empty,
                "Attachment · Ready",
                null,
                [],
                [
                    new("att_brief", "Executive Brief", "Summarize attached files into key findings and action items", "Synthesize the attached material into a clear executive summary with key takeaways and action items.", true),
                    new("att_paper", "Draft APA 7th Response", "Write an academic response formatted for Docs Pro", "Write a structured academic response addressing every requirement in the attached prompt, using APA 7th in-text citations and a References section.", true, AiAssistantMode.Academic),
                    new("att_table", "Extract Data Model", "Convert metrics or datasets into Sheets formula tables", "Extract the quantitative data from the attached source into clean GFM tables with Excel summary formulas (=SUM, =AVERAGE, =IF).", true, AiAssistantMode.Data),
                    new("att_slides", "Build Slide Outline", "Turn the attached material into a multi-slide deck", "Create a concise 6-slide presentation deck with Slide titles, key bullets, and Speaker Notes from the attached source.", true, AiAssistantMode.Slides),
                ]);
        }

        var badge = mode switch
        {
            AiAssistantMode.Academic => "Mode · Academic",
            AiAssistantMode.Code => "Mode · Code",
            AiAssistantMode.Data => "Mode · Data & Sheets",
            AiAssistantMode.Slides => "Mode · Slides",
            AiAssistantMode.MathLatex => "Mode · Math & TeX",
            AiAssistantMode.Vision => "Mode · Vision",
            _ => "Ready · Smart Assistant",
        };

        return new AiContentAnalysis(
            AiContentKind.Empty,
            badge,
            null,
            [],
            [
                new("start_doc", "Draft APA Paper", "Switch to Academic mode and start a structured Docs Pro draft", "Write a structured academic essay with APA 7th in-text citations and a References section on: ", false, AiAssistantMode.Academic),
                new("start_sheet", "Build Formula Table", "Switch to Data mode to generate tables & Excel formulas", "Build a multi-column financial/analytics Markdown table with Excel formulas (=SUM, =AVERAGE, =IF) for: ", false, AiAssistantMode.Data),
                new("start_slides", "Create Slide Deck", "Switch to Slides mode to outline a multi-slide presentation", "Create a 6-slide presentation deck with Slide 1..6 headings, concise bullets, and Speaker Notes on: ", false, AiAssistantMode.Slides),
                new("start_code", "Write & Debug Code", "Switch to Code mode for Anvil IDE scripts & tests", "Write clean, production-ready code with error handling and unit tests for: ", false, AiAssistantMode.Code),
                new("start_math", "Solve Math & TeX", "Switch to Math/TeX mode for proofs & equations", "Derive step-by-step using LaTeX display math ($$...$$) and clean proof formatting: ", false, AiAssistantMode.MathLatex),
            ]);
    }

    private static IReadOnlyList<AiSmartToolAction> BuildFollowupTools(AiContentKind kind, string? lang) => kind switch
    {
        AiContentKind.Code or AiContentKind.ShellScript =>
        [
            new("code_tests", "Generate Unit Tests", "Generate deterministic unit tests covering edge cases", $"Generate comprehensive unit tests covering normal inputs, boundary values, and error paths for the {(string.IsNullOrEmpty(lang) ? "code" : lang)} above.", true),
            new("code_bugs", "Audit Edge Cases", "Review for security, concurrency, and failure modes", "Audit the code above for edge cases, error-handling gaps, security issues, and show the hardened fix.", true),
            new("code_refactor", "Refactor & Optimize", "Improve readability, typing, and asymptotic efficiency", "Refactor and optimize the code above for clarity and performance while preserving its public contract.", true),
            new("code_explain", "Explain Step-by-Step", "Walk through control flow, complexity, and CLI usage", "Explain how the code above works line by line, including time/space complexity and an example invocation.", true),
        ],
        AiContentKind.TableData =>
        [
            new("tbl_formulas", "Add Excel Formulas", "Add =SUM, =AVERAGE, =IF variance and % share formulas", "Enhance the table above by adding computed Total, Average, Variance, and Status columns using native Excel formulas (=SUM, =AVERAGE, =IF) ready for Makaw Sheets.", true),
            new("tbl_insights", "Executive Insights", "Analyze key trends, outliers, and top/bottom performers", "Analyze the numbers in the table above: highlight the top drivers, outliers, variance risks, and 3 concrete recommendations.", true),
            new("tbl_chart", "Visualize SVG Chart", "Generate a clean vector bar/line chart SVG of this table", "Generate a clean, well-labeled ```svg bar chart visualizing the primary metrics from the table above (explicit width/height/viewBox and high-contrast labels).", true),
            new("tbl_slides", "Turn into Slide Deck", "Convert table findings into presentation slides", "Turn these tabular findings into a crisp 5-slide executive deck (`## Slide 1`..`## Slide 5`) with Speaker Notes.", true, AiAssistantMode.Slides),
        ],
        AiContentKind.SlideDeck =>
        [
            new("sld_notes", "Expand Speaker Notes", "Add timing, talking points, and transitions per slide", "Expand **Speaker Notes:** for every slide above with opening hooks, data talking points, and smooth transitions.", true),
            new("sld_tighten", "Tighten Slide Bullets", "Make every slide scannable (<=10 words per bullet)", "Rewrite the deck above so every bullet is ultra-crisp (<=10 words) while keeping all quantitative facts intact.", true),
            new("sld_visuals", "Add SVG Visual Slide", "Design an architectural or KPI SVG diagram for the deck", "Create a clean ```svg visual diagram summarizing the core thesis of this presentation deck.", true),
            new("sld_qa", "Add Anticipated Q&A", "Append 5 tough audience questions and crisp answers", "Append a final Q&A slide (`## Slide: Anticipated Q&A`) with 5 sharp stakeholder questions and concise answers.", true),
        ],
        AiContentKind.MathLatex =>
        [
            new("tex_verify", "Verify Proof Steps", "Audit every algebraic step and boundary assumption", "Audit the derivation above step-by-step, check edge cases/domain restrictions, and verify the final result.", true),
            new("tex_example", "Add Worked Example", "Plug in concrete numerical values step-by-step", "Add a complete worked numerical example illustrating the formula/theorem above with exact intermediate values.", true),
            new("tex_article", "Full LaTeX Paper", "Wrap cleanly in \\documentclass{article} with amsmath", "Convert the entire solution into a clean, self-contained compilable LaTeX document (\\documentclass{article}, amsmath, amssymb, theorem/proof environments).", true),
            new("tex_simplify", "Intuition Summary", "Explain the geometric/conceptual meaning plainly", "Give an intuitive conceptual explanation of why this result holds, suitable for quick study review.", true),
        ],
        AiContentKind.SvgDiagram =>
        [
            new("svg_polish", "Refine SVG & Labels", "Improve spacing, padding, legends, and legibility", "Refine the ```svg diagram above with cleaner margins, legible labels, balanced colors, and a clear legend.", true),
            new("svg_explain", "Annotate Diagram", "Summarize components and flow shown in the visual", "Provide a concise component-by-component walkthrough of the diagram above.", true),
            new("svg_doc", "Embed in Full Brief", "Wrap the diagram into a formatted Docs Pro report", "Write a short structured brief embedding this exact SVG diagram alongside key takeaways.", true),
        ],
        AiContentKind.ImageVision =>
        [
            new("vis_retouch", "Iris Slider Targets", "Give concrete Exposure, Contrast, Vibrance, Sharpen deltas", "Translate your analysis into concrete Iris Studio adjustment values (Exposure, Highlights, Shadows, Contrast, Saturation, Warmth, Sharpen, Vignette).", true),
            new("vis_crop", "Framing & Crop Advice", "Compare 16:9, 4:5, and 1:1 compositions", "Suggest the best aspect ratios (16:9, 4:5, 1:1) and framing improvements for editorial vs social delivery.", true),
            new("vis_doc", "Format Critique Report", "Turn this critique into a formatted Docs Pro paper", "Format this visual critique into a structured academic/studio report with headings and evaluation table.", true),
        ],
        _ =>
        [
            new("doc_apa", "Add APA 7th Citations", "Format references and in-text citations in APA 7th style", "Revise the draft above to include authoritative APA 7th in-text citations and a properly formatted References section.", true, AiAssistantMode.Academic),
            new("doc_polish", "Academic Polish", "Strengthen flow, transitions, and scholarly precision", "Polish the prose above for academic rigor, clear topic sentences, smooth transitions, and concise clarity.", true),
            new("doc_exec", "Executive Summary", "Condense into 5 high-impact bullets + action plan", "Distill the document above into a sharp 5-bullet executive summary plus concrete next steps.", true),
            new("doc_table", "Extract Summary Table", "Build a structured comparison table of key points", "Extract the core points or comparisons from the draft above into a clean GFM pipe table ready for Makaw Sheets.", true),
            new("doc_slides", "Convert to Slides", "Turn this document into a multi-slide presentation", "Transform the document above into a well-paced 6-slide presentation (`## Slide 1`..`## Slide 6`) with Speaker Notes.", true, AiAssistantMode.Slides),
        ],
    };
}
