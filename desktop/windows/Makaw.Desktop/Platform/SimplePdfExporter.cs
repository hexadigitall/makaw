using System.Globalization;
using System.Text;

namespace Makaw.Desktop.Platform;

internal enum PdfExportBlockKind { Heading1, Heading2, Heading3, Paragraph, Equation, Callout, ListItem, TableRow }

internal sealed record PdfExportBlock(PdfExportBlockKind Kind, string Text);

internal sealed record SlideExportPage(
    string Title,
    string Body,
    string RightColumn,
    bool IsDarkTheme,
    string AccentRgb,
    string BgRgb,
    string FgRgb,
    string SubRgb);

/// <summary>
/// Pure-C# PDF 1.4 vector generator (no external binaries or NuGet dependencies)
/// supporting multi-page portrait documents, academic LaTeX papers, and 16:9 presentation decks.
/// </summary>
internal static class SimplePdfExporter
{
    internal static void ExportDocumentPdf(string outputPath, string title, IReadOnlyList<PdfExportBlock> blocks)
    {
        const double pageW = 612;
        const double pageH = 792;
        const double marginX = 54;
        const double topY = 738;
        const double bottomY = 54;
        const double maxTextW = pageW - marginX * 2;

        var pages = new List<StringBuilder>();
        var current = new StringBuilder();
        var y = topY;

        void NewPage()
        {
            pages.Add(current);
            current = new StringBuilder();
            y = topY;
        }

        void EnsureSpace(double needed)
        {
            if (y - needed < bottomY) NewPage();
        }

        // Title banner
        var cleanTitle = Transliterate(title);
        if (!string.IsNullOrWhiteSpace(cleanTitle))
        {
            foreach (var line in WrapText(cleanTitle, 20, maxTextW))
            {
                EnsureSpace(26);
                DrawText(current, "F2", 20, marginX, y, line, "0.08 0.11 0.18");
                y -= 26;
            }
            current.AppendLine("0.82 0.85 0.90 RG 0.8 w");
            current.AppendFormat(CultureInfo.InvariantCulture, "{0:0.##} {1:0.##} m {2:0.##} {1:0.##} l S\n", marginX, y + 4, pageW - marginX);
            y -= 14;
        }

        foreach (var block in blocks)
        {
            var text = Transliterate(block.Text);
            if (string.IsNullOrWhiteSpace(text)) continue;

            switch (block.Kind)
            {
                case PdfExportBlockKind.Heading1:
                    EnsureSpace(32);
                    y -= 8;
                    foreach (var line in WrapText(text, 15, maxTextW))
                    {
                        EnsureSpace(20);
                        DrawText(current, "F2", 15, marginX, y, line, "0.10 0.14 0.24");
                        y -= 20;
                    }
                    y -= 4;
                    break;

                case PdfExportBlockKind.Heading2:
                    EnsureSpace(24);
                    y -= 4;
                    foreach (var line in WrapText(text, 13, maxTextW))
                    {
                        EnsureSpace(17);
                        DrawText(current, "F2", 13, marginX, y, line, "0.15 0.22 0.36");
                        y -= 17;
                    }
                    y -= 3;
                    break;

                case PdfExportBlockKind.Heading3:
                    EnsureSpace(20);
                    foreach (var line in WrapText(text, 11.5, maxTextW))
                    {
                        EnsureSpace(15);
                        DrawText(current, "F2", 11.5, marginX, y, line, "0.20 0.28 0.42");
                        y -= 15;
                    }
                    y -= 2;
                    break;

                case PdfExportBlockKind.Equation:
                {
                    var lines = WrapText(text, 11.5, maxTextW - 28);
                    var boxH = lines.Count * 16 + 14;
                    EnsureSpace(boxH + 8);
                    current.AppendLine("0.94 0.96 0.99 rg");
                    current.AppendFormat(CultureInfo.InvariantCulture, "{0:0.##} {1:0.##} {2:0.##} {3:0.##} re f\n",
                        marginX, y - boxH + 10, maxTextW, boxH);
                    y -= 8;
                    foreach (var line in lines)
                    {
                        DrawText(current, "F3", 11.5, marginX + 14, y, line, "0.10 0.18 0.35");
                        y -= 16;
                    }
                    y -= 10;
                    break;
                }

                case PdfExportBlockKind.Callout:
                {
                    var lines = WrapText(text, 10.5, maxTextW - 24);
                    var boxH = lines.Count * 15 + 12;
                    EnsureSpace(boxH + 8);
                    current.AppendLine("0.95 0.97 1.00 rg");
                    current.AppendFormat(CultureInfo.InvariantCulture, "{0:0.##} {1:0.##} {2:0.##} {3:0.##} re f\n",
                        marginX, y - boxH + 10, maxTextW, boxH);
                    current.AppendLine("0.23 0.51 0.96 rg");
                    current.AppendFormat(CultureInfo.InvariantCulture, "{0:0.##} {1:0.##} 3 {2:0.##} re f\n",
                        marginX, y - boxH + 10, boxH);
                    y -= 7;
                    foreach (var line in lines)
                    {
                        DrawText(current, "F1", 10.5, marginX + 12, y, line, "0.14 0.18 0.26");
                        y -= 15;
                    }
                    y -= 10;
                    break;
                }

                case PdfExportBlockKind.ListItem:
                    foreach (var (line, idx) in WrapText(text, 11, maxTextW - 18).Select((l, i) => (l, i)))
                    {
                        EnsureSpace(15);
                        if (idx == 0) DrawText(current, "F2", 11, marginX + 4, y, "-", "0.23 0.51 0.96");
                        DrawText(current, "F1", 11, marginX + 16, y, line, "0.14 0.16 0.22");
                        y -= 15;
                    }
                    y -= 2;
                    break;

                case PdfExportBlockKind.TableRow:
                    EnsureSpace(17);
                    DrawText(current, "F3", 9.5, marginX + 4, y, TruncateToWidth(text, 9.5, maxTextW - 8), "0.16 0.20 0.28");
                    y -= 15;
                    break;

                default:
                    foreach (var line in WrapText(text, 11, maxTextW))
                    {
                        EnsureSpace(15);
                        DrawText(current, "F1", 11, marginX, y, line, "0.14 0.16 0.22");
                        y -= 15;
                    }
                    y -= 6;
                    break;
            }
        }

        pages.Add(current);

        // Add page numbers
        for (var i = 0; i < pages.Count; i++)
        {
            DrawText(pages[i], "F1", 9, pageW - marginX - 48, 28, $"Page {i + 1} / {pages.Count}", "0.45 0.50 0.58");
        }

        WritePdfFile(outputPath, pageW, pageH, pages.Select(p => p.ToString()).ToArray());
    }

    internal static void ExportSlidesPdf(string outputPath, string deckTitle, IReadOnlyList<SlideExportPage> slides)
    {
        const double pageW = 792;
        const double pageH = 446;
        const double marginX = 48;
        var streams = new List<string>(slides.Count);

        for (var i = 0; i < slides.Count; i++)
        {
            var slide = slides[i];
            var sb = new StringBuilder();
            // Background
            sb.AppendFormat(CultureInfo.InvariantCulture, "{0} rg 0 0 {1:0.##} {2:0.##} re f\n", slide.BgRgb, pageW, pageH);
            // Top accent strip
            sb.AppendFormat(CultureInfo.InvariantCulture, "{0} rg 0 {1:0.##} {2:0.##} 6 re f\n", slide.AccentRgb, pageH - 6, pageW);

            var y = pageH - 64;
            foreach (var line in WrapText(Transliterate(slide.Title), 24, pageW - marginX * 2))
            {
                DrawText(sb, "F2", 24, marginX, y, line, slide.FgRgb);
                y -= 30;
            }
            y -= 8;

            var hasRight = !string.IsNullOrWhiteSpace(slide.RightColumn);
            var colW = hasRight ? (pageW - marginX * 2 - 28) / 2 : (pageW - marginX * 2);

            var leftY = y;
            foreach (var rawLine in (slide.Body ?? "").Split('\n'))
            {
                var lineText = Transliterate(LatexMathRenderer.RenderInlineTextWithMath(rawLine.Trim()));
                if (lineText.Length == 0) { leftY -= 10; continue; }
                foreach (var wline in WrapText(lineText, 14, colW))
                {
                    if (leftY < 48) break;
                    DrawText(sb, "F1", 14, marginX, leftY, wline, slide.SubRgb);
                    leftY -= 20;
                }
            }

            if (hasRight)
            {
                var rightX = marginX + colW + 28;
                var rightY = y;
                foreach (var rawLine in slide.RightColumn.Split('\n'))
                {
                    var lineText = Transliterate(LatexMathRenderer.RenderInlineTextWithMath(rawLine.Trim()));
                    if (lineText.Length == 0) { rightY -= 10; continue; }
                    foreach (var wline in WrapText(lineText, 14, colW))
                    {
                        if (rightY < 48) break;
                        DrawText(sb, "F1", 14, rightX, rightY, wline, slide.SubRgb);
                        rightY -= 20;
                    }
                }
            }

            DrawText(sb, "F1", 10, marginX, 20, Transliterate(deckTitle), slide.SubRgb);
            DrawText(sb, "F1", 10, pageW - marginX - 44, 20, $"{i + 1} / {slides.Count}", slide.SubRgb);
            streams.Add(sb.ToString());
        }

        WritePdfFile(outputPath, pageW, pageH, streams);
    }

    private static void WritePdfFile(string outputPath, double width, double height, IReadOnlyList<string> pageStreams)
    {
        var objects = new List<string>
        {
            "<< /Type /Catalog /Pages 2 0 R >>", // 1
            "", // 2: Pages placeholder
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>", // 3
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>", // 4
            "<< /Type /Font /Subtype /Type1 /BaseFont /Courier /Encoding /WinAnsiEncoding >>", // 5
        };

        var pageIds = new List<int>(pageStreams.Count);
        foreach (var content in pageStreams)
        {
            var contentBytes = Encoding.Latin1.GetByteCount(content);
            var contentId = objects.Count + 1;
            objects.Add($"<< /Length {contentBytes} >>\nstream\n{content}\nendstream");

            var pageId = objects.Count + 1;
            objects.Add(string.Format(CultureInfo.InvariantCulture,
                "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 {0:0.##} {1:0.##}] /Resources << /Font << /F1 3 0 R /F2 4 0 R /F3 5 0 R >> >> /Contents {2} 0 R >>",
                width, height, contentId));
            pageIds.Add(pageId);
        }

        objects[1] = $"<< /Type /Pages /Count {pageIds.Count} /Kids [{string.Join(" ", pageIds.Select(id => $"{id} 0 R"))}] >>";

        var tmpPath = $"{outputPath}.{Guid.NewGuid():N}.tmp";
        try
        {
            using (var fs = new FileStream(tmpPath, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            using (var bw = new BinaryWriter(fs, Encoding.Latin1))
            {
                void WriteLatin1(string s) => bw.Write(Encoding.Latin1.GetBytes(s));
                WriteLatin1("%PDF-1.4\n%\xE2\xE3\xCF\xD3\n");

                var offsets = new long[objects.Count + 1];
                for (var i = 0; i < objects.Count; i++)
                {
                    offsets[i + 1] = fs.Position;
                    WriteLatin1($"{i + 1} 0 obj\n{objects[i]}\nendobj\n");
                }

                var xrefPos = fs.Position;
                WriteLatin1($"xref\n0 {objects.Count + 1}\n");
                WriteLatin1("0000000000 65535 f \n");
                for (var i = 1; i <= objects.Count; i++)
                {
                    WriteLatin1($"{offsets[i]:0000000000} 00000 n \n");
                }

                WriteLatin1($"trailer\n<< /Size {objects.Count + 1} /Root 1 0 R >>\nstartxref\n{xrefPos}\n%%EOF\n");
            }
            File.Move(tmpPath, outputPath, overwrite: true);
        }
        catch
        {
            try { if (File.Exists(tmpPath)) File.Delete(tmpPath); } catch { }
            throw;
        }
    }

    private static void DrawText(StringBuilder sb, string font, double size, double x, double y, string text, string rgb)
    {
        sb.AppendFormat(CultureInfo.InvariantCulture, "BT /{0} {1:0.##} Tf {2} rg 1 0 0 1 {3:0.##} {4:0.##} Tm ({5}) Tj ET\n",
            font, size, rgb, x, y, EscapePdfString(text));
    }

    private static string EscapePdfString(string text)
    {
        var sb = new StringBuilder(text.Length + 8);
        foreach (var ch in text)
        {
            if (ch is '\\' or '(' or ')') sb.Append('\\').Append(ch);
            else if (ch >= 32 && ch <= 255) sb.Append(ch);
            else sb.Append('?');
        }
        return sb.ToString();
    }

    private static List<string> WrapText(string text, double fontSize, double maxWidth)
    {
        var avgCharW = fontSize * 0.52;
        var maxChars = Math.Max(16, (int)(maxWidth / avgCharW));
        var result = new List<string>();
        foreach (var hardLine in text.Split('\n'))
        {
            var words = hardLine.Split(' ', StringSplitOptions.RemoveEmptyEntries);
            if (words.Length == 0) { result.Add(""); continue; }
            var line = new StringBuilder();
            foreach (var word in words)
            {
                if (line.Length == 0)
                {
                    line.Append(word);
                }
                else if (line.Length + 1 + word.Length <= maxChars)
                {
                    line.Append(' ').Append(word);
                }
                else
                {
                    result.Add(line.ToString());
                    line.Clear();
                    line.Append(word);
                }
            }
            if (line.Length > 0) result.Add(line.ToString());
        }
        return result;
    }

    private static string TruncateToWidth(string text, double fontSize, double maxWidth)
    {
        var maxChars = Math.Max(16, (int)(maxWidth / (fontSize * 0.56)));
        return text.Length <= maxChars ? text : text[..(maxChars - 3)] + "...";
    }

    internal static string Transliterate(string input)
    {
        if (string.IsNullOrEmpty(input)) return "";
        var sb = new StringBuilder(input.Length);
        foreach (var ch in input)
        {
            sb.Append(ch switch
            {
                '—' or '–' => "-",
                '‘' or '’' => "'",
                '“' or '”' => "\"",
                '•' => "*",
                '…' => "...",
                '×' => "x",
                '÷' => "/",
                '±' => "+/-",
                '≤' => "<=",
                '≥' => ">=",
                '≠' => "!=",
                '≈' => "~=",
                '≡' => "===",
                '→' or '⇒' or '↦' => "->",
                '←' or '⇐' => "<-",
                '↔' or '⇔' => "<->",
                '∞' => "inf",
                '∑' => "SUM",
                '∏' => "PROD",
                '∫' or '∬' or '∮' => "INT",
                '√' => "sqrt",
                '∂' => "d",
                '∇' => "grad",
                '∈' => "in",
                '∉' => "not in",
                '∀' => "forall",
                '∃' => "exists",
                'ℝ' => "R",
                'ℕ' => "N",
                'ℤ' => "Z",
                'ℂ' => "C",
                'ℚ' => "Q",
                'α' => "alpha", 'β' => "beta", 'γ' => "gamma", 'δ' => "delta", 'ε' => "eps",
                'θ' => "theta", 'λ' => "lambda", 'μ' => "mu", 'π' => "pi", 'ρ' => "rho",
                'σ' => "sigma", 'τ' => "tau", 'φ' => "phi", 'ψ' => "psi", 'ω' => "omega",
                'Δ' => "Delta", 'Σ' => "Sigma", 'Ω' => "Omega", 'Φ' => "Phi", 'Ψ' => "Psi",
                '⁰' => "^0", '¹' => "^1", '²' => "^2", '³' => "^3", '⁴' => "^4",
                '⁵' => "^5", '⁶' => "^6", '⁷' => "^7", '⁸' => "^8", '⁹' => "^9",
                '₀' => "_0", '₁' => "_1", '₂' => "_2", '₃' => "_3", '₄' => "_4",
                '₅' => "_5", '₆' => "_6", '₇' => "_7", '₈' => "_8", '₉' => "_9",
                _ => ch <= 255 ? ch.ToString() : " ",
            });
        }
        return sb.ToString();
    }
}
