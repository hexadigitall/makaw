using System.Text;
using System.Text.RegularExpressions;

namespace Makaw.Desktop.Platform;

internal abstract record LatexBlock;

internal sealed record LatexHeadingBlock(int Level, string Number, string Text) : LatexBlock;
internal sealed record LatexParagraphBlock(string Text) : LatexBlock;
internal sealed record LatexEquationBlock(string RawLatex, string Rendered, int? EquationNumber) : LatexBlock;
internal sealed record LatexListBlock(bool Ordered, IReadOnlyList<string> Items) : LatexBlock;
internal sealed record LatexTableBlock(IReadOnlyList<IReadOnlyList<string>> Rows) : LatexBlock;
internal sealed record LatexCalloutBlock(string Kind, string Title, string Body) : LatexBlock;
internal sealed record LatexCodeBlock(string Code) : LatexBlock;

internal sealed record LatexDiagnostic(int Line, string Severity, string Message);

internal sealed record LatexParsedDocument(
    string Title,
    string Author,
    string Date,
    string? Abstract,
    IReadOnlyList<LatexBlock> Blocks,
    IReadOnlyList<(string Label, int BlockIndex, int CharOffset)> Outline,
    IReadOnlyList<LatexDiagnostic> Diagnostics);

/// <summary>
/// Pure-C# LaTeX parser and template provider for Makaw's split-pane LaTeX Workbench.
/// Supports instant mathematical typesetting and structural academic preview without external binaries.
/// </summary>
internal static class LatexDocumentParser
{
    internal const string TemplateArticle = @"\documentclass[11pt]{article}
\title{Makaw Research Notes}
\author{Makaw Desktop Author}
\date{\today}

\begin{document}
\maketitle

\begin{abstract}
A concise summary of key findings, derivations, and experimental benchmarks written natively in Makaw LaTeX Workbench.
\end{abstract}

\section{Introduction}
Energy-momentum conservation in relativistic mechanics relates total energy $E$, rest mass $m_0$, and momentum $p$ via:
\begin{equation}
E^2 = (pc)^2 + (m_0 c^2)^2
\end{equation}

\section{Analytical Formulation}
For a continuous distribution over $[a, b]$, the Gaussian integral satisfies:
$$ \int_{-\infty}^{\infty} e^{-x^2} \, dx = \sqrt{\pi} $$

\begin{itemize}
  \item \textbf{Zero external runtime:} Instant live equation rendering.
  \item \textbf{Publication PDF:} Export directly with built-in vector typesetting.
\end{itemize}

\end{document}";

    internal const string TemplateResearchPaper = @"\documentclass[11pt]{article}
\title{Scalable Native Rendering Pipelines on Modern Desktop Hardware}
\author{Makaw Systems Engineering}
\date{December 2026}

\begin{document}
\maketitle

\begin{abstract}
We present a clean-architecture desktop workspace integrating hardware-accelerated media, OOXML document editing, and live mathematical typesetting with sub-50ms interaction latency.
\end{abstract}

\section{System Architecture}
Each subsystem preserves strict isolation between presentation shells and platform storage adapters.

\subsection{Throughput Model}
Given $N$ concurrent jobs and service rate $\mu$, expected latency scales as:
\begin{equation}
T(N) = \frac{1}{\mu - \lambda} + \alpha \log_2(N)
\end{equation}

\section{Empirical Comparison}
\begin{tabular}{|l|c|r|}
\hline
Engine & Cold Start (ms) & Memory (MB) \\
\hline
Native WinUI 3 & 180 & 48 \\
Web Wrapper & 920 & 310 \\
\hline
\end{tabular}

\end{document}";

    internal const string TemplateMathProofs = @"\documentclass{article}
\title{Foundations of Analysis & Linear Operators}
\author{Mathematics Department}
\date{\today}

\begin{document}
\maketitle

\section{Eigenvalue Bounds}
\begin{theorem}
Let $A \in \mathbb{R}^{n \times n}$ be symmetric. Then all eigenvalues $\lambda_i$ of $A$ are real, and eigenvectors corresponding to distinct eigenvalues are orthogonal.
\end{theorem}

\begin{proof}
Suppose $A v = \lambda v$ with $v \neq 0$. Taking the inner product with $\overline{v}$ gives $\lambda \|v\|^2 = \overline{\lambda} \|v\|^2$, so $\lambda \in \mathbb{R}$.
\end{proof}

\section{Matrix Identity}
\begin{equation}
\det(I + A) = \prod_{i=1}^{n} (1 + \lambda_i)
\end{equation}

\end{document}";

    internal const string TemplateTechnicalReport = @"\documentclass{report}
\title{Quarterly Engineering & Reliability Report}
\author{Platform Operations}
\date{Q4 2026}

\begin{document}
\maketitle

\section{Executive Summary}
All five core subsystems met latency and reliability targets across portable and packaged deployments.

\section{Key Metrics}
\begin{enumerate}
  \item Mean startup latency reduced by $42\%$ via lazy folder indexing.
  \item Availability reached $99.98\%$ with zero unhandled native faults.
\end{enumerate}

\section{Forecasting Model}
Projected capacity $C_t$ follows:
$$ C_t = C_0 (1 + r)^t + \sum_{k=1}^{t} \Delta_k $$

\end{document}";

    internal static LatexParsedDocument Parse(string source)
    {
        var text = (source ?? "").Replace("\r\n", "\n").Replace('\r', '\n');
        var title = ExtractCommandArg(text, "title") ?? "Untitled LaTeX Document";
        var author = ExtractCommandArg(text, "author") ?? "";
        var date = ExtractCommandArg(text, "date") ?? "";
        if (date == @"\today") date = DateTime.Now.ToString("MMMM d, yyyy");
        title = CleanInlineText(title);
        author = CleanInlineText(author);
        date = CleanInlineText(date);

        var body = text;
        var docStart = text.IndexOf(@"\begin{document}", StringComparison.Ordinal);
        if (docStart >= 0)
        {
            body = text[(docStart + @"\begin{document}".Length)..];
            var docEnd = body.IndexOf(@"\end{document}", StringComparison.Ordinal);
            if (docEnd >= 0) body = body[..docEnd];
        }

        // Strip single-line % comments (not escaped \%)
        var lines = body.Split('\n')
            .Select(StripLineComment)
            .ToArray();
        body = string.Join('\n', lines);

        string? abstractText = null;
        body = Regex.Replace(body, @"\\begin\{abstract\}([\s\S]*?)\\end\{abstract\}", m =>
        {
            abstractText = CleanInlineText(m.Groups[1].Value);
            return "";
        });

        body = body.Replace(@"\maketitle", "", StringComparison.Ordinal)
                   .Replace(@"\newpage", "", StringComparison.Ordinal)
                   .Replace(@"\clearpage", "", StringComparison.Ordinal)
                   .Replace(@"\tableofcontents", "", StringComparison.Ordinal);

        var blocks = new List<LatexBlock>();
        var outline = new List<(string Label, int BlockIndex, int CharOffset)>();

        int sec = 0, sub = 0, subsub = 0, eqNum = 0;

        // Tokenize body sequentially by scanning environments, display equations, and sections.
        var pos = 0;
        var paraBuf = new StringBuilder();

        void FlushParagraph()
        {
            var raw = paraBuf.ToString().Trim();
            paraBuf.Clear();
            if (raw.Length == 0) return;
            foreach (var chunk in Regex.Split(raw, @"\n\s*\n"))
            {
                var cleaned = CleanInlineText(chunk);
                if (!string.IsNullOrWhiteSpace(cleaned))
                {
                    blocks.Add(new LatexParagraphBlock(cleaned));
                }
            }
        }

        while (pos < body.Length)
        {
            // Display $$ ... $$
            if (pos + 1 < body.Length && body[pos] == '$' && body[pos + 1] == '$')
            {
                var end = body.IndexOf("$$", pos + 2, StringComparison.Ordinal);
                if (end >= 0)
                {
                    FlushParagraph();
                    var rawMath = body[(pos + 2)..end].Trim();
                    blocks.Add(new LatexEquationBlock(rawMath, LatexMathRenderer.RenderMathToUnicode(rawMath), null));
                    pos = end + 2;
                    continue;
                }
            }

            // Display \[ ... \]
            if (pos + 1 < body.Length && body[pos] == '\\' && body[pos + 1] == '[')
            {
                var end = body.IndexOf(@"\]", pos + 2, StringComparison.Ordinal);
                if (end >= 0)
                {
                    FlushParagraph();
                    var rawMath = body[(pos + 2)..end].Trim();
                    blocks.Add(new LatexEquationBlock(rawMath, LatexMathRenderer.RenderMathToUnicode(rawMath), null));
                    pos = end + 2;
                    continue;
                }
            }

            if (body[pos] == '\\')
            {
                if (TryMatchHeading(body, pos, out var level, out var headingText, out var nextPos))
                {
                    FlushParagraph();
                    var cleanHeading = CleanInlineText(headingText);
                    string num;
                    if (level == 1) { sec++; sub = 0; subsub = 0; num = sec.ToString(); }
                    else if (level == 2) { sub++; subsub = 0; num = $"{Math.Max(1, sec)}.{sub}"; }
                    else { subsub++; num = $"{Math.Max(1, sec)}.{Math.Max(1, sub)}.{subsub}"; }

                    outline.Add(($"{num} {cleanHeading}", blocks.Count, Math.Max(0, text.IndexOf(headingText, StringComparison.Ordinal))));
                    blocks.Add(new LatexHeadingBlock(level, num, cleanHeading));
                    pos = nextPos;
                    continue;
                }

                if (TryMatchEnvironment(body, pos, out var envName, out var envBody, out var afterEnv))
                {
                    FlushParagraph();
                    switch (envName)
                    {
                        case "equation" or "equation*" or "align" or "align*" or "gather" or "gather*":
                            var numbered = !envName.EndsWith('*');
                            var eq = envBody.Trim();
                            int? n = numbered ? ++eqNum : null;
                            blocks.Add(new LatexEquationBlock(eq, LatexMathRenderer.RenderMathToUnicode(eq), n));
                            var offset = Math.Max(0, text.IndexOf(eq, StringComparison.Ordinal));
                            if (numbered) outline.Add(($"Eq ({n})", blocks.Count - 1, offset));
                            else outline.Add(($"∑ Block {blocks.Count}", blocks.Count - 1, offset));
                            break;

                        case "itemize" or "enumerate":
                            var items = ParseListItems(envBody);
                            if (items.Count > 0) blocks.Add(new LatexListBlock(envName == "enumerate", items));
                            break;

                        case "tabular":
                            var rows = ParseTabular(envBody);
                            if (rows.Count > 0) blocks.Add(new LatexTableBlock(rows));
                            break;

                        case "theorem" or "lemma" or "definition" or "proposition" or "corollary" or "remark" or "proof" or "quote":
                            var kindLabel = char.ToUpperInvariant(envName[0]) + envName[1..];
                            blocks.Add(new LatexCalloutBlock(envName, kindLabel, CleanInlineText(envBody)));
                            break;

                        case "verbatim" or "lstlisting":
                            blocks.Add(new LatexCodeBlock(envBody.Trim('\r', '\n')));
                            break;

                        default:
                            var plain = CleanInlineText(envBody);
                            if (!string.IsNullOrWhiteSpace(plain)) blocks.Add(new LatexParagraphBlock(plain));
                            break;
                    }
                    pos = afterEnv;
                    continue;
                }
            }

            paraBuf.Append(body[pos]);
            pos++;
        }

        FlushParagraph();
        var diagnostics = Validate(text);
        return new LatexParsedDocument(title, author, date, abstractText, blocks, outline, diagnostics);
    }

    internal static IReadOnlyList<LatexDiagnostic> Validate(string source)
    {
        var diags = new List<LatexDiagnostic>();
        var text = (source ?? "").Replace("\r\n", "\n");
        var lines = text.Split('\n');
        var braceBalance = 0;
        var inDisplayDollar = false;
        var displayStartLine = 1;
        var envStack = new Stack<(string Name, int Line)>();
        var envPattern = new Regex(@"\\(begin|end)\{([^}]+)\}");

        for (var i = 0; i < lines.Length; i++)
        {
            var lineNum = i + 1;
            var line = StripLineComment(lines[i]);
            for (var j = 0; j < line.Length; j++)
            {
                if (line[j] == '\\' && j + 1 < line.Length) { j++; continue; }
                if (line[j] == '$' && j + 1 < line.Length && line[j + 1] == '$')
                {
                    if (!inDisplayDollar) displayStartLine = lineNum;
                    inDisplayDollar = !inDisplayDollar;
                    j++;
                    continue;
                }
                if (line[j] == '{') braceBalance++;
                else if (line[j] == '}')
                {
                    braceBalance--;
                    if (braceBalance < 0)
                    {
                        diags.Add(new LatexDiagnostic(lineNum, "Warning", "Unmatched closing brace '}'"));
                        braceBalance = 0;
                    }
                }
            }

            foreach (Match m in envPattern.Matches(line))
            {
                var kind = m.Groups[1].Value;
                var name = m.Groups[2].Value.Trim();
                if (kind == "begin") envStack.Push((name, lineNum));
                else
                {
                    if (envStack.Count == 0)
                        diags.Add(new LatexDiagnostic(lineNum, "Warning", $"\\end{{{name}}} without matching \\begin{{{name}}}"));
                    else
                    {
                        var top = envStack.Pop();
                        if (!string.Equals(top.Name, name, StringComparison.Ordinal))
                            diags.Add(new LatexDiagnostic(lineNum, "Warning", $"Expected \\end{{{top.Name}}} (opened on line {top.Line}), found \\end{{{name}}}"));
                    }
                }
            }
        }

        if (braceBalance > 0)
            diags.Add(new LatexDiagnostic(lines.Length, "Warning", $"{braceBalance} unclosed '{{' brace(s) in document"));
        if (inDisplayDollar)
            diags.Add(new LatexDiagnostic(displayStartLine, "Warning", "Unclosed $$ display math block"));
        while (envStack.Count > 0)
        {
            var (name, line) = envStack.Pop();
            diags.Add(new LatexDiagnostic(line, "Warning", $"Unclosed \\begin{{{name}}} environment"));
        }
        return diags;
    }

    internal static void ExportHtml(string path, LatexParsedDocument parsed)
    {
        var sb = new StringBuilder();
        sb.AppendLine("<!DOCTYPE html><html><head><meta charset=\"utf-8\">");
        sb.AppendLine($"<title>{System.Net.WebUtility.HtmlEncode(parsed.Title)}</title>");
        sb.AppendLine("<style>body{font-family:Cambria,Georgia,serif;max-width:780px;margin:48px auto;line-height:1.7;color:#0f172a;padding:0 24px}h1.title{text-align:center;margin-bottom:4px}.meta{text-align:center;color:#475569;margin-bottom:24px}.abs{background:#f8fafc;border:1px solid #cbd5e1;border-radius:6px;padding:12px 18px;margin-bottom:24px}.eq{background:#f8fafc;border:1px solid #e2e8f0;border-radius:6px;padding:10px 16px;text-align:center;font-family:'Cambria Math',serif;font-size:1.15em;margin:12px 0}.callout{border-left:3px solid #2563eb;background:#f8fafc;padding:10px 14px;margin:12px 0}table{border-collapse:collapse;width:100%;margin:12px 0}td{border:1px solid #cbd5e1;padding:6px 10px}</style></head><body>");
        sb.AppendLine($"<h1 class=\"title\">{System.Net.WebUtility.HtmlEncode(parsed.Title)}</h1>");
        var meta = string.Join(" &middot; ", new[] { parsed.Author, parsed.Date }.Where(s => !string.IsNullOrWhiteSpace(s)).Select(System.Net.WebUtility.HtmlEncode));
        if (meta.Length > 0) sb.AppendLine($"<div class=\"meta\">{meta}</div>");
        if (!string.IsNullOrWhiteSpace(parsed.Abstract))
            sb.AppendLine($"<div class=\"abs\"><strong>Abstract:</strong> {System.Net.WebUtility.HtmlEncode(parsed.Abstract)}</div>");
        foreach (var block in parsed.Blocks)
        {
            switch (block)
            {
                case LatexHeadingBlock h:
                    sb.AppendLine($"<h{Math.Clamp(h.Level + 1, 2, 4)}>{System.Net.WebUtility.HtmlEncode(h.Number + " " + h.Text)}</h{Math.Clamp(h.Level + 1, 2, 4)}>");
                    break;
                case LatexEquationBlock eq:
                    var num = eq.EquationNumber is { } n ? $" <span style=\"float:right;color:#64748b\">({n})</span>" : "";
                    sb.AppendLine($"<div class=\"eq\">{System.Net.WebUtility.HtmlEncode(eq.Rendered)}{num}</div>");
                    break;
                case LatexCalloutBlock c:
                    sb.AppendLine($"<div class=\"callout\"><strong>{System.Net.WebUtility.HtmlEncode(c.Title)}.</strong> {System.Net.WebUtility.HtmlEncode(c.Body)}</div>");
                    break;
                case LatexListBlock list:
                    var tag = list.Ordered ? "ol" : "ul";
                    sb.AppendLine($"<{tag}>");
                    foreach (var item in list.Items) sb.AppendLine($"<li>{System.Net.WebUtility.HtmlEncode(item)}</li>");
                    sb.AppendLine($"</{tag}>");
                    break;
                case LatexTableBlock tbl:
                    sb.AppendLine("<table>");
                    foreach (var row in tbl.Rows)
                    {
                        sb.Append("<tr>");
                        foreach (var cell in row) sb.Append($"<td>{System.Net.WebUtility.HtmlEncode(cell)}</td>");
                        sb.AppendLine("</tr>");
                    }
                    sb.AppendLine("</table>");
                    break;
                case LatexCodeBlock code:
                    sb.AppendLine($"<pre>{System.Net.WebUtility.HtmlEncode(code.Code)}</pre>");
                    break;
                case LatexParagraphBlock p:
                    sb.AppendLine($"<p>{System.Net.WebUtility.HtmlEncode(p.Text)}</p>");
                    break;
            }
        }
        sb.AppendLine("</body></html>");
        File.WriteAllText(path, sb.ToString(), new UTF8Encoding(false));
    }

    private static bool TryMatchHeading(string s, int pos, out int level, out string title, out int nextPos)
    {
        level = 0;
        title = "";
        nextPos = pos;
        foreach (var (cmd, lvl) in new[] { (@"\subsubsection", 3), (@"\subsection", 2), (@"\section", 1) })
        {
            if (!s.AsSpan(pos).StartsWith(cmd, StringComparison.Ordinal)) continue;
            var p = pos + cmd.Length;
            if (p < s.Length && s[p] == '*') p++;
            while (p < s.Length && char.IsWhiteSpace(s[p])) p++;
            if (p >= s.Length || s[p] != '{') continue;
            title = ReadBraceGroup(s, ref p);
            level = lvl;
            nextPos = p;
            return true;
        }
        return false;
    }

    private static bool TryMatchEnvironment(string s, int pos, out string envName, out string envBody, out int nextPos)
    {
        envName = "";
        envBody = "";
        nextPos = pos;
        const string prefix = @"\begin{";
        if (!s.AsSpan(pos).StartsWith(prefix, StringComparison.Ordinal)) return false;
        var close = s.IndexOf('}', pos + prefix.Length);
        if (close < 0 || close - (pos + prefix.Length) > 40) return false;
        envName = s[(pos + prefix.Length)..close].Trim();
        var endToken = $"\\end{{{envName}}}";
        var endIdx = s.IndexOf(endToken, close + 1, StringComparison.Ordinal);
        if (endIdx < 0) return false;
        envBody = s[(close + 1)..endIdx];
        nextPos = endIdx + endToken.Length;
        return true;
    }

    private static List<string> ParseListItems(string body)
    {
        var items = new List<string>();
        var parts = Regex.Split(body, @"\\item(?:\[[^\]]*\])?");
        foreach (var part in parts.Skip(1))
        {
            var cleaned = CleanInlineText(part);
            if (!string.IsNullOrWhiteSpace(cleaned)) items.Add(cleaned);
        }
        return items;
    }

    private static List<IReadOnlyList<string>> ParseTabular(string body)
    {
        var trimmed = body.Trim();
        if (trimmed.StartsWith('{'))
        {
            var p = 0;
            _ = ReadBraceGroup(trimmed, ref p);
            trimmed = trimmed[p..];
        }
        trimmed = trimmed.Replace(@"\hline", "", StringComparison.Ordinal);
        var rows = new List<IReadOnlyList<string>>();
        foreach (var rawRow in trimmed.Split(@"\\", StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
        {
            var cells = rawRow.Split('&').Select(c => CleanInlineText(c)).ToArray();
            if (cells.Length > 0 && cells.Any(c => !string.IsNullOrEmpty(c))) rows.Add(cells);
        }
        return rows;
    }

    private static string? ExtractCommandArg(string source, string command)
    {
        var token = "\\" + command;
        var idx = source.IndexOf(token, StringComparison.Ordinal);
        if (idx < 0) return null;
        var p = idx + token.Length;
        while (p < source.Length && char.IsWhiteSpace(source[p])) p++;
        if (p >= source.Length || source[p] != '{') return null;
        return ReadBraceGroup(source, ref p);
    }

    private static string ReadBraceGroup(string s, ref int pos)
    {
        if (pos >= s.Length || s[pos] != '{') return "";
        pos++;
        var start = pos;
        var depth = 1;
        while (pos < s.Length && depth > 0)
        {
            if (s[pos] == '\\' && pos + 1 < s.Length) { pos += 2; continue; }
            if (s[pos] == '{') depth++;
            else if (s[pos] == '}') depth--;
            pos++;
        }
        var end = depth == 0 ? pos - 1 : pos;
        return end >= start ? s[start..end] : "";
    }

    private static string StripLineComment(string line)
    {
        for (var i = 0; i < line.Length; i++)
        {
            if (line[i] == '\\' && i + 1 < line.Length) { i++; continue; }
            if (line[i] == '%') return line[..i];
        }
        return line;
    }

    internal static string CleanInlineText(string text)
    {
        if (string.IsNullOrWhiteSpace(text)) return "";
        var s = text;
        s = LatexMathRenderer.RenderInlineTextWithMath(s);
        foreach (var cmd in new[] { "textbf", "textit", "emph", "texttt", "underline", "textrm", "textsc" })
        {
            s = Regex.Replace(s, $@"\\{cmd}\{{([^{{}}]*)\}}", "$1");
        }
        s = Regex.Replace(s, @"\\cite\{([^}]*)\}", "[$1]");
        s = Regex.Replace(s, @"\\ref\{([^}]*)\}", "[$1]");
        s = Regex.Replace(s, @"\\label\{[^}]*\}", "");
        s = s.Replace(@"\\", "\n", StringComparison.Ordinal)
             .Replace(@"\&", "&", StringComparison.Ordinal)
             .Replace(@"\%", "%", StringComparison.Ordinal)
             .Replace(@"\_", "_", StringComparison.Ordinal)
             .Replace(@"---", "—", StringComparison.Ordinal)
             .Replace(@"--", "–", StringComparison.Ordinal)
             .Replace("~", " ", StringComparison.Ordinal);
        return Regex.Replace(s, @"[ \t]+", " ").Trim();
    }
}
