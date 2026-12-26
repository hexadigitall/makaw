using System.Net;
using System.Text;
using System.Text.RegularExpressions;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

/// <summary>
/// Exports Makaw AI replies and formatted multi-section documents to DOCX, PDF,
/// HTML, XLSX, PPTX, LaTeX (.tex), SVG, Markdown (.md), or detected source code files.
/// Delegates OOXML and vector PDF creation to Makaw's native writers.
/// </summary>
internal static class AiMultiFormatExporter
{
    internal static (string Extension, string Label, string Content) DetectPrimaryCodeBlock(string markdown)
    {
        var m = Regex.Match(markdown ?? "", @"```([A-Za-z0-9_+#.-]*)[ \t]*\r?\n([\s\S]*?)```");
        if (!m.Success)
            return (".txt", "Plain Text", markdown ?? "");

        var lang = m.Groups[1].Value.Trim().ToLowerInvariant();
        var body = m.Groups[2].Value.TrimEnd();
        return lang switch
        {
            "csharp" or "cs" or "c#" => (".cs", "C# Source", body),
            "python" or "py" => (".py", "Python Script", body),
            "javascript" or "js" => (".js", "JavaScript", body),
            "typescript" or "ts" => (".ts", "TypeScript", body),
            "tsx" => (".tsx", "TypeScript JSX", body),
            "jsx" => (".jsx", "React JSX", body),
            "html" or "htm" => (".html", "HTML Document", body),
            "css" => (".css", "Stylesheet", body),
            "json" => (".json", "JSON", body),
            "sql" => (".sql", "SQL Script", body),
            "latex" or "tex" => (".tex", "LaTeX Source", body),
            "powershell" or "ps1" => (".ps1", "PowerShell Script", body),
            "bash" or "sh" or "zsh" => (".sh", "Shell Script", body),
            "java" => (".java", "Java Source", body),
            "cpp" or "c++" or "cc" => (".cpp", "C++ Source", body),
            "c" => (".c", "C Source", body),
            "rust" or "rs" => (".rs", "Rust Source", body),
            "go" or "golang" => (".go", "Go Source", body),
            "xml" => (".xml", "XML Document", body),
            "xaml" => (".xaml", "XAML Markup", body),
            "yaml" or "yml" => (".yaml", "YAML", body),
            "svg" => (".svg", "SVG Vector Graphic", body),
            _ => (".txt", "Code Snippet", body),
        };
    }

    internal static List<(string Name, List<List<string>> Rows)> ExtractMarkdownTables(string markdown)
    {
        var tables = new List<(string Name, List<List<string>> Rows)>();
        var lines = (markdown ?? "").Replace("\r\n", "\n").Split('\n');
        var current = new List<List<string>>();

        void Flush()
        {
            if (current.Count > 0)
            {
                tables.Add(($"Table{tables.Count + 1}", current));
                current = [];
            }
        }

        foreach (var raw in lines)
        {
            var t = raw.Trim();
            if (t.StartsWith('|') && t.EndsWith('|') && t.Length > 2)
            {
                if (Regex.IsMatch(t, @"^\|[\s:\-\|]+\|$")) continue;
                var cells = t.Trim('|').Split('|').Select(c => DocxWriter.CleanMarkdownText(c.Trim())).ToList();
                current.Add(cells);
            }
            else
            {
                Flush();
            }
        }
        Flush();

        if (tables.Count == 0)
        {
            var rows = lines
                .Select(l => l.Trim())
                .Where(l => l.Length > 0 && !l.StartsWith("<!--", StringComparison.Ordinal))
                .Select(l => new List<string> { DocxWriter.CleanMarkdownText(l) })
                .ToList();
            if (rows.Count == 0) rows.Add([""]);
            tables.Add(("Sheet1", rows));
        }

        return tables;
    }

    internal static string BuildStandaloneHtml(string title, string markdown)
    {
        var bodySb = new StringBuilder();
        var lines = (markdown ?? "").Replace("\r\n", "\n").Split('\n');
        var inFence = false;
        var fenceLang = "";
        var fenceBuf = new StringBuilder();
        var inList = false;
        var i = 0;

        void CloseList()
        {
            if (!inList) return;
            bodySb.AppendLine("</ul>");
            inList = false;
        }

        while (i < lines.Length)
        {
            var raw = lines[i];
            var trimmed = raw.Trim();

            if (trimmed.StartsWith("```", StringComparison.Ordinal))
            {
                if (!inFence)
                {
                    CloseList();
                    inFence = true;
                    fenceLang = trimmed[3..].Trim().ToLowerInvariant();
                    fenceBuf.Clear();
                }
                else
                {
                    inFence = false;
                    var content = fenceBuf.ToString().TrimEnd();
                    if (fenceLang == "svg" && content.Contains("<svg", StringComparison.OrdinalIgnoreCase))
                    {
                        bodySb.AppendLine($"<figure class=\"svg-figure\">{SanitizeSvgForHtml(content)}</figure>");
                    }
                    else
                    {
                        var cls = string.IsNullOrEmpty(fenceLang) ? "" : $" class=\"language-{WebUtility.HtmlEncode(fenceLang)}\"";
                        bodySb.AppendLine($"<pre><code{cls}>{WebUtility.HtmlEncode(content)}</code></pre>");
                    }
                }
                i++;
                continue;
            }

            if (inFence)
            {
                fenceBuf.AppendLine(raw);
                i++;
                continue;
            }

            if (trimmed.StartsWith("<!--", StringComparison.Ordinal) && trimmed.EndsWith("-->", StringComparison.Ordinal))
            {
                if (trimmed.Contains("pagebreak", StringComparison.OrdinalIgnoreCase))
                    bodySb.AppendLine("<hr class=\"pagebreak\" />");
                i++;
                continue;
            }

            if (trimmed.StartsWith("<svg", StringComparison.OrdinalIgnoreCase))
            {
                CloseList();
                var svgSb = new StringBuilder(raw);
                while (!raw.Contains("</svg>", StringComparison.OrdinalIgnoreCase) && i + 1 < lines.Length)
                {
                    i++;
                    raw = lines[i];
                    svgSb.AppendLine().Append(raw);
                }
                bodySb.AppendLine($"<figure class=\"svg-figure\">{SanitizeSvgForHtml(svgSb.ToString())}</figure>");
                i++;
                continue;
            }

            if (trimmed.StartsWith('|') && trimmed.EndsWith('|') && trimmed.Length > 2)
            {
                CloseList();
                var tableRows = new List<string[]>();
                while (i < lines.Length && lines[i].Trim().StartsWith('|') && lines[i].Trim().EndsWith('|'))
                {
                    var tl = lines[i].Trim();
                    i++;
                    if (Regex.IsMatch(tl, @"^\|[\s:\-\|]+\|$")) continue;
                    tableRows.Add(tl.Trim('|').Split('|').Select(c => c.Trim()).ToArray());
                }
                if (tableRows.Count > 0)
                {
                    bodySb.AppendLine("<table><thead><tr>");
                    foreach (var cell in tableRows[0])
                        bodySb.AppendLine($"<th>{InlineHtml(cell)}</th>");
                    bodySb.AppendLine("</tr></thead><tbody>");
                    foreach (var row in tableRows.Skip(1))
                    {
                        bodySb.AppendLine("<tr>");
                        foreach (var cell in row)
                            bodySb.AppendLine($"<td>{InlineHtml(cell)}</td>");
                        bodySb.AppendLine("</tr>");
                    }
                    bodySb.AppendLine("</tbody></table>");
                }
                continue;
            }

            if (trimmed.Length == 0) { CloseList(); i++; continue; }
            if (trimmed.StartsWith("### ", StringComparison.Ordinal)) { CloseList(); bodySb.AppendLine($"<h3>{InlineHtml(trimmed[4..])}</h3>"); }
            else if (trimmed.StartsWith("## ", StringComparison.Ordinal)) { CloseList(); bodySb.AppendLine($"<h2>{InlineHtml(trimmed[3..])}</h2>"); }
            else if (trimmed.StartsWith("# ", StringComparison.Ordinal)) { CloseList(); bodySb.AppendLine($"<h1>{InlineHtml(trimmed[2..])}</h1>"); }
            else if (trimmed.StartsWith("> ", StringComparison.Ordinal)) { CloseList(); bodySb.AppendLine($"<blockquote>{InlineHtml(trimmed[2..])}</blockquote>"); }
            else if (trimmed.StartsWith("- ", StringComparison.Ordinal) || trimmed.StartsWith("* ", StringComparison.Ordinal))
            {
                if (!inList) { bodySb.AppendLine("<ul>"); inList = true; }
                bodySb.AppendLine($"<li>{InlineHtml(trimmed[2..])}</li>");
            }
            else
            {
                CloseList();
                bodySb.AppendLine($"<p>{InlineHtml(trimmed)}</p>");
            }
            i++;
        }
        CloseList();

        var safeTitle = WebUtility.HtmlEncode(string.IsNullOrWhiteSpace(title) ? "Makaw AI Document" : title);
        return $$"""
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width, initial-scale=1.0" />
<title>{{safeTitle}}</title>
<style>
  body { font-family: "Segoe UI", system-ui, -apple-system, sans-serif; color: #18181b; background: #ffffff; max-width: 920px; margin: 36px auto; padding: 0 24px; line-height: 1.65; }
  h1, h2, h3 { color: #0f172a; margin-top: 1.4em; margin-bottom: 0.45em; }
  h1 { font-size: 1.85rem; border-bottom: 2px solid #e2e8f0; padding-bottom: 8px; }
  pre { background: #0f172a; color: #e2e8f0; padding: 14px 16px; border-radius: 8px; overflow-x: auto; font-family: "Cascadia Code", Consolas, monospace; font-size: 0.9rem; }
  code { font-family: "Cascadia Code", Consolas, monospace; background: #f1f5f9; padding: 2px 5px; border-radius: 4px; font-size: 0.9em; }
  pre code { background: transparent; padding: 0; }
  table { border-collapse: collapse; width: 100%; margin: 16px 0; font-size: 0.95rem; }
  th, td { border: 1px solid #cbd5e1; padding: 8px 12px; text-align: left; }
  th { background: #f8fafc; font-weight: 600; }
  blockquote { border-left: 4px solid #3b82f6; margin: 14px 0; padding: 6px 14px; background: #f8fafc; color: #334155; }
  figure.svg-figure { margin: 18px 0; padding: 12px; border: 1px solid #e2e8f0; border-radius: 8px; text-align: center; background: #ffffff; }
  hr.pagebreak { border: 0; border-top: 1px dashed #cbd5e1; margin: 28px 0; page-break-after: always; }
</style>
</head>
<body>
{{bodySb}}
</body>
</html>
""";
    }

    internal static string BuildLatexDocument(string title, string markdown)
    {
        var fencedTex = Regex.Match(markdown ?? "", @"```(?:latex|tex)[ \t]*\r?\n([\s\S]*?)```", RegexOptions.IgnoreCase);
        if (fencedTex.Success)
        {
            var inner = fencedTex.Groups[1].Value.Trim();
            if (inner.Contains(@"\documentclass", StringComparison.Ordinal))
                return inner;
            return WrapLatex(title, inner);
        }

        var sb = new StringBuilder();
        var lines = (markdown ?? "").Replace("\r\n", "\n").Split('\n');
        var inList = false;
        var inFence = false;

        void CloseList()
        {
            if (!inList) return;
            sb.AppendLine(@"\end{itemize}");
            inList = false;
        }

        foreach (var raw in lines)
        {
            var t = raw.Trim();
            if (t.StartsWith("```", StringComparison.Ordinal))
            {
                CloseList();
                if (!inFence) { inFence = true; sb.AppendLine(@"\begin{verbatim}"); }
                else { inFence = false; sb.AppendLine(@"\end{verbatim}"); }
                continue;
            }
            if (inFence) { sb.AppendLine(raw); continue; }
            if (t.StartsWith("<!--", StringComparison.Ordinal) && t.EndsWith("-->", StringComparison.Ordinal))
            {
                if (t.Contains("pagebreak", StringComparison.OrdinalIgnoreCase)) sb.AppendLine(@"\newpage");
                continue;
            }
            if (t.Length == 0) { CloseList(); sb.AppendLine(); continue; }
            if (t.StartsWith("### ", StringComparison.Ordinal)) { CloseList(); sb.AppendLine($@"\subsubsection*{{{EscapeLatex(t[4..])}}}"); }
            else if (t.StartsWith("## ", StringComparison.Ordinal)) { CloseList(); sb.AppendLine($@"\section{{{EscapeLatex(t[3..])}}}"); }
            else if (t.StartsWith("# ", StringComparison.Ordinal)) { CloseList(); sb.AppendLine($@"\section*{{{EscapeLatex(t[2..])}}}"); }
            else if (t.StartsWith("- ", StringComparison.Ordinal) || t.StartsWith("* ", StringComparison.Ordinal))
            {
                if (!inList) { sb.AppendLine(@"\begin{itemize}"); inList = true; }
                sb.AppendLine($@"  \item {EscapeLatex(t[2..])}");
            }
            else
            {
                CloseList();
                sb.AppendLine(EscapeLatex(t));
            }
        }
        if (inFence) sb.AppendLine(@"\end{verbatim}");
        CloseList();
        return WrapLatex(title, sb.ToString());
    }

    internal static async Task ExportAsync(string markdown, string format, string outputPath, string title)
    {
        var fmt = (format ?? "md").Trim().ToLowerInvariant();
        var dir = Path.GetDirectoryName(outputPath);
        if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);

        switch (fmt)
        {
            case "docx":
            {
                var preset = DocumentAiTransformService.DetectPresetFromText(markdown) ?? DocScholarlyPreset.Standard;
                var layout = DocPageLayout.ForPreset(preset);
                await Task.Run(() => DocxWriter.SaveDocx(outputPath, markdown, options: null, embeddedImages: null, explicitLayout: layout));
                break;
            }
            case "pdf":
            {
                var blocks = DocxWriter.BuildPdfBlocks(markdown);
                await Task.Run(() => SimplePdfExporter.ExportDocumentPdf(outputPath, title, blocks));
                break;
            }
            case "html":
                await File.WriteAllTextAsync(outputPath, BuildStandaloneHtml(title, markdown), Encoding.UTF8);
                break;
            case "xlsx":
            {
                var wb = new SpreadsheetWorkbook(Path.GetFileName(outputPath), [new SpreadsheetSheet("Sheet1", 25, 10)]);
                var (count, _, _) = FolioAiWorkbookAndDeckService.ApplyAiOutputToWorkbook(wb, 0, markdown, replaceWorkbook: true);
                if (count == 0)
                {
                    var tables = ExtractMarkdownTables(markdown);
                    var sheets = new List<SpreadsheetSheet>(tables.Count);
                    foreach (var (name, rows) in tables)
                    {
                        var maxCols = Math.Max(1, rows.Max(r => r.Count));
                        var sheet = new SpreadsheetSheet(name, Math.Max(rows.Count + 4, 15), Math.Max(maxCols + 2, 6));
                        for (var r = 0; r < rows.Count; r++)
                        {
                            for (var c = 0; c < rows[r].Count; c++)
                            {
                                sheet.RawInputs[(r + 1, c + 1)] = rows[r][c];
                                if (r == 0 && rows.Count > 1)
                                    sheet.CellStyles[(1, c + 1)] = new SheetCellStyle(Bold: true);
                            }
                        }
                        sheets.Add(sheet);
                    }
                    wb = new SpreadsheetWorkbook(Path.GetFileName(outputPath), sheets);
                }
                await Task.Run(() => XlsxWorkbookWriter.SaveXlsx(outputPath, wb));
                break;
            }
            case "pptx":
            {
                var slides = FolioAiWorkbookAndDeckService.ParseAiSlidesDeck(markdown, DeckThemeKind.ObsidianExecutive);
                if (slides.Count == 0) slides = BuildSlidesFromMarkdown(title, markdown);
                var deck = new PresentationDeck(Path.GetFileName(outputPath), DeckThemeKind.ObsidianExecutive, slides);
                await Task.Run(() => PptxDeckWriter.SavePptx(outputPath, deck));
                break;
            }
            case "tex":
                await File.WriteAllTextAsync(outputPath, BuildLatexDocument(title, markdown), Encoding.UTF8);
                break;
            case "svg":
            {
                var m = Regex.Match(markdown ?? "", @"<svg[\s\S]*?</svg>", RegexOptions.IgnoreCase);
                if (!m.Success) throw new InvalidOperationException("No SVG diagram found in this message.");
                await File.WriteAllTextAsync(outputPath, m.Value, Encoding.UTF8);
                break;
            }
            case "code":
            {
                var (_, _, content) = DetectPrimaryCodeBlock(markdown);
                await File.WriteAllTextAsync(outputPath, content, Encoding.UTF8);
                break;
            }
            default:
                await File.WriteAllTextAsync(outputPath, markdown ?? "", Encoding.UTF8);
                break;
        }
    }

    private static List<PresentationSlide> BuildSlidesFromMarkdown(string title, string markdown)
    {
        var slides = new List<PresentationSlide>();
        var lines = (markdown ?? "").Replace("\r\n", "\n").Split('\n');
        var curTitle = string.IsNullOrWhiteSpace(title) ? "Makaw AI Presentation" : title;
        var curBody = new StringBuilder();

        void Flush()
        {
            var body = curBody.ToString().Trim();
            if (body.Length > 0 || slides.Count == 0)
                slides.Add(new PresentationSlide(curTitle, DocxWriter.CleanMarkdownText(body)));
            curBody.Clear();
        }

        foreach (var raw in lines)
        {
            var t = raw.Trim();
            if (t.StartsWith("# ", StringComparison.Ordinal) || t.StartsWith("## ", StringComparison.Ordinal))
            {
                Flush();
                curTitle = DocxWriter.CleanMarkdownText(t.TrimStart('#', ' '));
            }
            else if (!t.StartsWith("<!--", StringComparison.Ordinal))
            {
                curBody.AppendLine(raw);
            }
        }
        Flush();
        return slides;
    }

    private static string InlineHtml(string text)
    {
        var enc = WebUtility.HtmlEncode(text ?? "");
        enc = Regex.Replace(enc, @"\[([^\]]+)\]\((https?://[^)]+)\)", "<a href=\"$2\">$1</a>");
        enc = Regex.Replace(enc, @"\*\*([^*]+)\*\*", "<strong>$1</strong>");
        enc = Regex.Replace(enc, @"\*([^*]+)\*", "<em>$1</em>");
        enc = Regex.Replace(enc, @"`([^`]+)`", "<code>$1</code>");
        return enc;
    }

    private static string SanitizeSvgForHtml(string svg)
    {
        var clean = Regex.Replace(svg ?? "", @"<script[\s\S]*?</script>", "", RegexOptions.IgnoreCase);
        clean = Regex.Replace(clean, @"\son[a-z]+\s*=\s*(?:""[^""]*""|'[^']*'|[^\s>]+)", "", RegexOptions.IgnoreCase);
        return clean;
    }

    private static string WrapLatex(string title, string body) => $$"""
\documentclass[11pt]{article}
\usepackage[utf8]{inputenc}
\usepackage{amsmath,amssymb}
\usepackage{geometry}
\geometry{margin=1in}
\title{{{EscapeLatexPlain(string.IsNullOrWhiteSpace(title) ? "Makaw AI Document" : title)}}}
\date{\today}
\begin{document}
\maketitle

{{body.Trim()}}

\end{document}
""";

    private static string EscapeLatexPlain(string text) =>
        (text ?? "")
            .Replace(@"\", @"\textbackslash{}")
            .Replace("{", @"\{")
            .Replace("}", @"\}")
            .Replace("#", @"\#")
            .Replace("$", @"\$")
            .Replace("%", @"\%")
            .Replace("&", @"\&")
            .Replace("_", @"\_");

    private static string EscapeLatex(string text)
    {
        // Keep inline $...$ math intact while escaping prose metacharacters outside math spans.
        var parts = Regex.Split(text ?? "", @"(\$\$[\s\S]*?\$\$|\$[^$\n]+\$)");
        var sb = new StringBuilder();
        foreach (var part in parts)
        {
            if (part.StartsWith('$')) { sb.Append(part); continue; }
            var escaped = EscapeLatexPlain(part);
            escaped = Regex.Replace(escaped, @"\*\*([^*]+)\*\*", @"\textbf{$1}");
            escaped = Regex.Replace(escaped, @"\*([^*]+)\*", @"\textit{$1}");
            escaped = Regex.Replace(escaped, @"`([^`]+)`", @"\texttt{$1}");
            sb.Append(escaped);
        }
        return sb.ToString();
    }
}
