using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

/// <summary>
/// Deep AI integration helpers across Makaw Sheets (workbook/formula modeling &amp; evaluation),
/// Makaw Slides (multi-slide layout &amp; speaker-note synthesis), Makaw LaTeX (.tex proofs &amp; structure),
/// and Docs Pro (automatic bibliography/citations synchronization).
/// </summary>
internal static class FolioAiWorkbookAndDeckService
{
    internal static string BuildSheetsAiSystemPrompt(string mode) => mode switch
    {
        "formula" =>
            "You are an expert Excel/Makaw Sheets formula engineer. Output ONLY a single valid spreadsheet formula starting with '=' (no Markdown fences, no prose). " +
            "Supported functions: SUM, AVERAGE, AVG, MIN, MAX, MEDIAN, COUNT, COUNTA, IF, IFNA, AND, OR, NOT, VLOOKUP, INDEX, MATCH, SUMIF, COUNTIF, AVERAGEIF, ABS, ROUND, ROUNDUP, ROUNDDOWN, SQRT, POWER, MOD, INT, FLOOR, CEILING, LN, LOG10, LOG, EXP, SIN, COS, TAN, CONCAT, CONCATENATE, LEN, UPPER, LOWER, TRIM, LEFT, RIGHT, MID, PROPER, SUBSTITUTE, PI, TODAY. " +
            "Always use exact cell coordinates matching the active sheet context.",

        "summary" =>
            "You are an expert financial and data modeler in Makaw Sheets. Output a clean `### Sheet: Summary` Markdown pipe table summarizing key KPIs from the active workbook context using live Excel formulas (=SUM(...), =AVERAGE(...), =MIN(...), =MAX(...), =COUNTIF(...), etc.) referencing the existing sheet (e.g., `'Sheet1'!B2:B10` or direct cells if same sheet). Do NOT include conversational preamble.",

        _ =>
            "You are an expert financial and spreadsheet modeler inside Makaw Sheets. Output one or more structured Markdown pipe tables, each headed by `### Sheet: <SheetName>` (use clean sheet names like `Variance Model` or `Sales Analysis`, plus optional `### Sheet: Executive Summary`).\n" +
            "CRITICAL RULES:\n" +
            "- Keep raw numeric inputs as plain numbers WITHOUT '$' or ',' separators (e.g., `125000`, not `$125,000`) so formulas evaluate numerically.\n" +
            "- Use REAL live spreadsheet formulas starting with `=` for EVERY computed column and Total/Summary row (e.g., `=D2-C2`, `=(D2-C2)/C2`, `=IF(D2>C2,\"Unfavorable\",IF(D2<C2,\"Favorable\",\"On Budget\"))`, `=IF(ABS(F2)>0.10,\"Review Required\",\"Within Tolerance\")`, `=SUM(C2:C9)`).\n" +
            "- Supported functions: SUM, AVERAGE, MIN, MAX, MEDIAN, COUNT, COUNTA, IF, AND, OR, NOT, VLOOKUP, INDEX, MATCH, SUMIF, COUNTIF, AVERAGEIF, ABS, ROUND, ROUNDUP, ROUNDDOWN, CONCAT.\n" +
            "- Output ONLY headings and Markdown pipe tables (no preamble or postscript).",
    };

    internal static string BuildWorkbookContextSummary(SpreadsheetWorkbook wb, int activeSheetIndex, int selRow, int selCol)
    {
        if (wb.Sheets.Count == 0) return "(Empty workbook)";
        var sb = new StringBuilder();
        var active = wb.Sheets[Math.Clamp(activeSheetIndex, 0, wb.Sheets.Count - 1)];
        var curRaw = active.GetRaw(selRow, selCol);
        var curDisp = active.GetFormattedDisplay(selRow, selCol);
        sb.AppendLine($"Active Sheet: {active.Name}");
        sb.AppendLine($"Selected Cell: {SpreadsheetWorkbook.ColumnName(selCol)}{selRow} (raw=\"{curRaw}\", display=\"{curDisp}\")");
        sb.AppendLine();

        foreach (var sheet in wb.Sheets.Take(4))
        {
            sb.AppendLine($"### Sheet: {sheet.Name} ({sheet.RowCount}x{sheet.ColumnCount})");
            var maxRow = 0;
            var maxCol = 0;
            foreach (var k in sheet.RawInputs.Keys)
            {
                if (k.Row <= 35 && k.Col <= 16)
                {
                    if (k.Row > maxRow) maxRow = k.Row;
                    if (k.Col > maxCol) maxCol = k.Col;
                }
            }
            if (maxRow == 0 || maxCol == 0)
            {
                sb.AppendLine("(Blank sheet)");
                sb.AppendLine();
                continue;
            }
            for (var r = 1; r <= maxRow; r++)
            {
                var rowCells = new List<string>(maxCol);
                for (var c = 1; c <= maxCol; c++)
                {
                    var cell = sheet.GetRaw(r, c);
                    if (string.IsNullOrEmpty(cell)) cell = sheet.GetDisplay(r, c);
                    rowCells.Add(cell.Replace("|", "\\|").Replace("\r", " ").Replace("\n", " ").Trim());
                }
                sb.Append("| ").Append(string.Join(" | ", rowCells)).AppendLine(" |");
                if (r == 1)
                {
                    sb.Append("| ").Append(string.Join(" | ", Enumerable.Repeat("---", maxCol))).AppendLine(" |");
                }
            }
            sb.AppendLine();
        }
        return sb.ToString();
    }

    internal static (int SheetCount, int RowCount, int FormulaCount) ApplyAiOutputToWorkbook(
        SpreadsheetWorkbook wb,
        int activeSheetIndex,
        string aiOutput,
        bool replaceWorkbook)
    {
        var parsedSheets = ParseAiWorkbookSheets(aiOutput);
        if (parsedSheets.Count == 0)
            return (0, 0, 0);

        var totalRows = 0;
        var formulaCount = 0;

        SpreadsheetSheet BuildSheet(string name, List<List<string>> rows)
        {
            var maxCols = Math.Max(6, rows.Max(r => r.Count) + 2);
            var minRows = Math.Max(25, rows.Count + 6);
            var sheet = new SpreadsheetSheet(SanitizeSheetName(name), minRows, maxCols);
            var headers = rows.Count > 0 ? rows[0] : [];
            var colFormats = headers.Select(DetectColumnFormat).ToArray();

            for (var r = 0; r < rows.Count; r++)
            {
                totalRows++;
                for (var c = 0; c < rows[r].Count; c++)
                {
                    var rawCell = rows[r][c].Trim();
                    var (normalized, parsedFmt) = NormalizeSheetCellValue(rawCell, isHeader: r == 0);
                    sheet.RawInputs[(r + 1, c + 1)] = normalized;
                    if (normalized.StartsWith('=')) formulaCount++;

                    var colFmt = c < colFormats.Length ? colFormats[c] : SheetNumberFormat.General;
                    var finalFmt = parsedFmt != SheetNumberFormat.General ? parsedFmt : (r > 0 ? colFmt : SheetNumberFormat.General);
                    var isBold = r == 0 || (r == rows.Count - 1 && rows[r].Count > 0 && rows[r][0].Contains("total", StringComparison.OrdinalIgnoreCase));
                    if (isBold || finalFmt != SheetNumberFormat.General)
                    {
                        sheet.CellStyles[(r + 1, c + 1)] = new SheetCellStyle(Bold: isBold, NumberFormat: finalFmt);
                    }
                }
            }
            return sheet;
        }

        if (replaceWorkbook)
        {
            wb.Sheets.Clear();
            foreach (var (name, rows) in parsedSheets)
            {
                wb.Sheets.Add(BuildSheet(UniqueSheetName(wb, name), rows));
            }
        }
        else
        {
            var idx = Math.Clamp(activeSheetIndex, 0, Math.Max(0, wb.Sheets.Count - 1));
            var (firstName, firstRows) = parsedSheets[0];
            var updatedFirst = BuildSheet(
                firstName is "Sheet1" or "Table1" && wb.Sheets.Count > 0 ? wb.Sheets[idx].Name : firstName,
                firstRows);
            if (wb.Sheets.Count > 0)
                wb.Sheets[idx] = updatedFirst;
            else
                wb.Sheets.Add(updatedFirst);

            foreach (var (name, rows) in parsedSheets.Skip(1))
            {
                wb.Sheets.Add(BuildSheet(UniqueSheetName(wb, name), rows));
            }
        }

        wb.EvaluateAll();
        return (parsedSheets.Count, totalRows, formulaCount);
    }

    internal static string ExtractSingleFormula(string aiOutput)
    {
        var text = (aiOutput ?? "").Trim();
        var fence = Regex.Match(text, @"```[a-zA-Z]*\s*([\s\S]*?)```");
        if (fence.Success) text = fence.Groups[1].Value.Trim();
        text = text.Trim('`', ' ', '\r', '\n');
        var m = Regex.Match(text, @"(=[^\r\n]+)");
        return m.Success ? m.Groups[1].Value.Trim() : text;
    }

    private static List<(string Name, List<List<string>> Rows)> ParseAiWorkbookSheets(string aiOutput)
    {
        var result = new List<(string Name, List<List<string>> Rows)>();
        var lines = (aiOutput ?? "").Replace("\r\n", "\n").Split('\n');
        var currentName = "Sheet1";
        var table = new List<List<string>>();

        void Flush()
        {
            if (table.Count == 0) return;
            result.Add((currentName, table));
            table = [];
        }

        foreach (var raw in lines)
        {
            var t = raw.Trim();
            if (t.StartsWith('#'))
            {
                Flush();
                var h = t.TrimStart('#', ' ');
                h = Regex.Replace(h, @"^Sheet\s*\d*\s*:\s*", "", RegexOptions.IgnoreCase).Trim();
                if (h.Length > 0) currentName = h;
                continue;
            }
            if (t.StartsWith('|') && t.EndsWith('|') && t.Length > 2)
            {
                if (Regex.IsMatch(t, @"^\|[\s:\-\|]+\|$")) continue;
                var cells = t.Trim('|').Split('|').Select(c => DocxWriter.CleanMarkdownText(c.Trim())).ToList();
                table.Add(cells);
            }
            else if (table.Count > 0 && t.Length == 0)
            {
                Flush();
                currentName = $"Sheet{result.Count + 1}";
            }
        }
        Flush();

        if (result.Count == 0)
        {
            var fallback = AiMultiFormatExporter.ExtractMarkdownTables(aiOutput ?? "");
            foreach (var f in fallback) result.Add(f);
        }
        return result;
    }

    private static SheetNumberFormat DetectColumnFormat(string header)
    {
        var h = (header ?? "").ToLowerInvariant();
        if (h.Contains('%') || h.Contains("percent") || h.Contains("pct") || h.Contains("margin") || h.Contains("share") || h.Contains("rate"))
            return SheetNumberFormat.Percent;
        if (h.Contains('$') || h.Contains("budget") || h.Contains("actual") || h.Contains("variance ($") ||
            h.Contains("revenue") || h.Contains("sales") || h.Contains("cost") || h.Contains("price") || h.Contains("profit") || h.Contains("amount"))
            return SheetNumberFormat.Currency;
        return SheetNumberFormat.General;
    }

    private static (string Value, SheetNumberFormat Format) NormalizeSheetCellValue(string raw, bool isHeader)
    {
        if (isHeader || raw.Length == 0 || raw.StartsWith('='))
            return (raw.Trim('`'), SheetNumberFormat.General);

        var cleaned = raw.Trim('`', ' ');
        // Currency numeric string e.g. $125,000 or -$4,250.50 -> 125000 / -4250.50
        var curMatch = Regex.Match(cleaned, @"^([+-]?)\$\s*([\d,]+(?:\.\d+)?)$|^\(\$\s*([\d,]+(?:\.\d+)?)\)$");
        if (curMatch.Success)
        {
            var neg = curMatch.Groups[3].Success ? "-" : curMatch.Groups[1].Value;
            var numStr = (curMatch.Groups[3].Success ? curMatch.Groups[3].Value : curMatch.Groups[2].Value).Replace(",", "");
            if (double.TryParse(neg + numStr, NumberStyles.Any, CultureInfo.InvariantCulture, out _))
                return (neg + numStr, SheetNumberFormat.Currency);
        }

        // Comma-grouped pure number e.g. 125,000 -> 125000
        if (Regex.IsMatch(cleaned, @"^[+-]?\d{1,3}(?:,\d{3})+(?:\.\d+)?$"))
        {
            var numStr = cleaned.Replace(",", "");
            if (double.TryParse(numStr, NumberStyles.Any, CultureInfo.InvariantCulture, out _))
                return (numStr, SheetNumberFormat.General);
        }

        // Percentage literal e.g. 12.5% -> 0.125
        var pctMatch = Regex.Match(cleaned, @"^([+-]?\d+(?:\.\d+)?)\s*%$");
        if (pctMatch.Success && double.TryParse(pctMatch.Groups[1].Value, NumberStyles.Any, CultureInfo.InvariantCulture, out var pct))
        {
            return ((pct / 100.0).ToString("0.######", CultureInfo.InvariantCulture), SheetNumberFormat.Percent);
        }

        return (cleaned, SheetNumberFormat.General);
    }

    private static string SanitizeSheetName(string name)
    {
        var s = Regex.Replace(name ?? "Sheet1", @"[\[\]\*\?/\\:]", " ").Trim();
        if (s.Length == 0) s = "Sheet1";
        return s.Length > 31 ? s[..31].Trim() : s;
    }

    private static string UniqueSheetName(SpreadsheetWorkbook wb, string desired)
    {
        var baseName = SanitizeSheetName(desired);
        var candidate = baseName;
        var n = 2;
        while (wb.Sheets.Any(s => string.Equals(s.Name, candidate, StringComparison.OrdinalIgnoreCase)))
        {
            var suffix = $" {n++}";
            candidate = baseName.Length + suffix.Length > 31
                ? baseName[..Math.Max(1, 31 - suffix.Length)] + suffix
                : baseName + suffix;
        }
        return candidate;
    }

    // ---------- Slides AI ----------

    internal static string BuildSlidesAiSystemPrompt(string mode) => mode switch
    {
        "notes" =>
            "You are a concise scientific & executive presentation coach. Output ONLY 2-4 crisp speaker-note sentences directly for the active slide (no Markdown headings or preamble).",

        "slide" =>
            "You are an expert presentation designer in Makaw Slides. Rewrite/improve ONLY the active slide using this exact format:\n" +
            "## <Slide Title>\n" +
            "Layout: TitleAndBullets|TwoColumn|SectionHeader|EquationShowcase\n" +
            "- Concise bullet points (1 line each)\n" +
            "(Optional `Right:` header followed by bullets for TwoColumn)\n" +
            "Notes: <2-3 spoken presenter sentences>",

        _ =>
            "You are an expert academic and executive presentation designer in Makaw Slides. Create a complete, well-structured multi-slide presentation deck separated by `---` lines.\n" +
            "Use this exact per-slide format:\n" +
            "## Slide N: <Clear Slide Title>\n" +
            "Layout: TitleSlide|TitleAndBullets|TwoColumn|SectionHeader|EquationShowcase\n" +
            "- Concise key points or compact Markdown pipe table rows\n" +
            "(When Layout is TwoColumn, add a `Right:` line before right-column bullets)\n" +
            "Notes: <2-3 clear speaker note sentences>\n\n" +
            "Rules:\n" +
            "- Respect any requested slide count (default 7-8 slides: Title, Problem/Context, Mechanism/Architecture, Methodology, Empirical Data/Table, Limitations/Risks, Outlook/Conclusion, References).\n" +
            "- Keep slide body text scannable; put richer explanation in `Notes:`.\n" +
            "- Output ONLY the slides separated by `---` (no conversational intro or outro).",
    };

    internal static string BuildDeckContextSummary(PresentationDeck deck, int activeSlideIndex)
    {
        var sb = new StringBuilder();
        sb.AppendLine($"Presentation: {deck.FileName} · {deck.Slides.Count} slide(s) · Theme: {deck.Theme}");
        for (var i = 0; i < deck.Slides.Count; i++)
        {
            sb.AppendLine($"  Slide {i + 1}: {deck.Slides[i].Title}");
        }
        var active = deck.Slides[Math.Clamp(activeSlideIndex, 0, Math.Max(0, deck.Slides.Count - 1))];
        sb.AppendLine();
        sb.AppendLine($"Active Slide ({activeSlideIndex + 1}/{deck.Slides.Count}):");
        sb.AppendLine($"Title: {active.Title}");
        if (!string.IsNullOrWhiteSpace(active.Body)) sb.AppendLine($"Body:\n{active.Body}");
        if (!string.IsNullOrWhiteSpace(active.RightColumn)) sb.AppendLine($"Right Column:\n{active.RightColumn}");
        if (!string.IsNullOrWhiteSpace(active.Notes)) sb.AppendLine($"Notes: {active.Notes}");
        return sb.ToString();
    }

    internal static List<PresentationSlide> ParseAiSlidesDeck(string aiOutput, DeckThemeKind theme)
    {
        var raw = (aiOutput ?? "").Replace("\r\n", "\n").Trim();
        if (raw.Length == 0)
            return [new PresentationSlide("Slide 1", "")];

        var firstSlideHeading = Regex.Match(raw, @"(?m)^#{1,2}\s+Slide\s+1\b", RegexOptions.IgnoreCase);
        if (firstSlideHeading.Success && firstSlideHeading.Index > 0)
            raw = raw[firstSlideHeading.Index..].Trim();

        // Split on --- horizontal dividers first; if single chunk contains multiple ## headings, split by ## headings.
        var chunks = Regex.Split(raw, @"(?m)^---\s*$")
            .Select(c => c.Trim())
            .Where(c => c.Length > 0)
            .ToList();

        if (chunks.Count <= 1)
        {
            chunks = Regex.Split(raw, @"(?m)(?=^#{1,2}\s+)")
                .Select(c => c.Trim())
                .Where(c => c.Length > 0)
                .ToList();
        }

        var slides = new List<PresentationSlide>(chunks.Count);
        foreach (var chunk in chunks)
        {
            var lines = chunk.Split('\n');
            var title = "";
            var layout = slides.Count == 0 ? SlideLayoutKind.TitleSlide : SlideLayoutKind.TitleAndBullets;
            var left = new StringBuilder();
            var right = new StringBuilder();
            var notes = new StringBuilder();
            var target = 0; // 0=left, 1=right, 2=notes

            foreach (var rawLine in lines)
            {
                var line = rawLine.TrimEnd();
                var t = line.Trim();
                if (t.StartsWith("<!--", StringComparison.Ordinal)) continue;

                if (title.Length == 0 && (t.StartsWith("# ", StringComparison.Ordinal) || t.StartsWith("## ", StringComparison.Ordinal)))
                {
                    var cleanedTitle = DocxWriter.CleanMarkdownText(t.TrimStart('#', ' '));
                    cleanedTitle = Regex.Replace(cleanedTitle, @"^Slide\s+\d+\s*[:.-]\s*", "", RegexOptions.IgnoreCase).Trim();
                    title = cleanedTitle;
                    continue;
                }

                var layoutMatch = Regex.Match(t, @"^\*{0,2}Layout\*{0,2}\s*:\s*(.+)$", RegexOptions.IgnoreCase);
                if (layoutMatch.Success)
                {
                    if (Enum.TryParse<SlideLayoutKind>(layoutMatch.Groups[1].Value.Trim(), ignoreCase: true, out var parsedLayout))
                        layout = parsedLayout;
                    continue;
                }

                var notesMatch = Regex.Match(t, @"^\*{0,2}(?:Speaker\s+)?Notes\*{0,2}\s*:\s*(.*)$", RegexOptions.IgnoreCase);
                if (notesMatch.Success)
                {
                    target = 2;
                    var tail = DocxWriter.CleanMarkdownText(notesMatch.Groups[1].Value.Trim());
                    if (tail.Length > 0) notes.AppendLine(tail);
                    continue;
                }

                if (Regex.IsMatch(t, @"^\*{0,2}Right(?:\s+Column)?\*{0,2}\s*:\s*$", RegexOptions.IgnoreCase))
                {
                    layout = SlideLayoutKind.TwoColumn;
                    target = 1;
                    continue;
                }

                var cleanLine = CleanSlideLinePreservingLatex(line);
                if (target == 2) notes.AppendLine(cleanLine);
                else if (target == 1) right.AppendLine(cleanLine);
                else left.AppendLine(cleanLine);
            }

            if (title.Length == 0)
            {
                var firstNonEmpty = left.ToString().Split('\n').FirstOrDefault(l => !string.IsNullOrWhiteSpace(l))?.Trim() ?? $"Slide {slides.Count + 1}";
                title = firstNonEmpty.Length > 80 ? firstNonEmpty[..80] : firstNonEmpty;
            }

            var slide = new PresentationSlide(
                title: title,
                body: left.ToString().Trim(),
                rightColumn: right.ToString().Trim(),
                notes: notes.ToString().Trim(),
                layout: layout);
            if (!string.IsNullOrWhiteSpace(slide.Title) || !string.IsNullOrWhiteSpace(slide.Body))
                slides.Add(slide);
        }

        if (slides.Count == 0)
            slides.Add(new PresentationSlide("Slide 1", DocxWriter.CleanMarkdownText(raw)));

        return slides;
    }

    private static string CleanSlideLinePreservingLatex(string line)
    {
        var t = (line ?? "").TrimEnd();
        if (t.Contains('$'))
            return Regex.Replace(t, @"\*\*([^*]+)\*\*", "$1");
        if (t.TrimStart().StartsWith("|", StringComparison.Ordinal))
            return t;
        return DocxWriter.CleanMarkdownText(t);
    }

    // ---------- LaTeX AI ----------

    internal static string BuildLatexAiSystemPrompt(string mode) => mode switch
    {
        "section" =>
            "You are an expert LaTeX mathematician and scientist. Output ONLY clean LaTeX source fragment(s) ready to insert into an existing .tex paper (use \\section, align, pmatrix, proof, booktabs tables cleanly). No Markdown prose or wrapping commentary.",

        "fix" =>
            "You are an expert LaTeX typesetter. Return ONLY the complete fixed, clean, compilable .tex document resolving any unbalanced braces/environments, missing packages (amsmath, amssymb, amsthm, booktabs), and formatting flaws. No commentary.",

        _ =>
            "You are an expert academic LaTeX typesetter in Makaw LaTeX. Output ONLY a complete, clean, well-indented .tex document starting with \\documentclass[11pt]{article} that includes:\n" +
            "\\usepackage[utf8]{inputenc}, \\usepackage{amsmath,amssymb,amsthm,booktabs,geometry}\n" +
            "Define \\newtheorem{theorem}{Theorem} when proofs are present, include \\title{...}, \\author{...}, \\maketitle, and use clean align, pmatrix, proof, and booktabs (\\toprule/\\midrule/\\bottomrule) environments.\n" +
            "Do NOT wrap in Markdown or add explanatory commentary outside the .tex source.",
    };

    internal static string ExtractCleanLatexSource(string aiOutput)
    {
        var raw = (aiOutput ?? "").Replace("\r\n", "\n").Trim();
        var fence = Regex.Match(raw, @"```(?:latex|tex)?[ \t]*\n([\s\S]*?)```", RegexOptions.IgnoreCase);
        if (fence.Success)
            return fence.Groups[1].Value.Trim() + "\n";
        return raw + "\n";
    }

    // ---------- Docs Pro Auto-Citation Sync ----------

    internal static CitationDocumentState SyncReferencesIntoCitationsState(string markdown, CitationDocumentState current)
    {
        var text = (markdown ?? "").Replace("\r\n", "\n");
        var secMatch = Regex.Match(text, @"(?im)^(?:#{1,3}\s+)?\*{0,2}(References|Works Cited|Bibliography)\*{0,2}\s*$");
        if (!secMatch.Success) return current;

        var afterHeading = text[(secMatch.Index + secMatch.Length)..];
        var nextSection = Regex.Match(afterHeading, @"(?m)^(?:#{1,2}\s+\S|\[\^e?\d+\]:)");
        var refBlock = nextSection.Success ? afterHeading[..nextSection.Index] : afterHeading;

        var style = secMatch.Groups[1].Value.Trim().ToLowerInvariant() switch
        {
            "works cited" => CitationStyle.Mla9,
            "bibliography" => CitationStyle.Chicago,
            _ => current.Style,
        };

        var lines = refBlock.Split('\n')
            .Select(l => Regex.Replace(l.Trim(), @"^<!--[\s\S]*?-->$", "").Trim())
            .Where(l => l.Length > 15 && !l.StartsWith("<!--", StringComparison.Ordinal))
            .ToList();

        if (lines.Count == 0) return current;

        var entries = current.Entries.ToList();
        var idx = entries.Count + 1;
        foreach (var line in lines)
        {
            var clean = DocxWriter.CleanMarkdownText(Regex.Replace(line, @"^(\[\d+\]|[-*])\s*", "")).Trim();
            if (clean.Length < 15) continue;

            var yearMatch = Regex.Match(clean, @"\b(19\d{2}|20\d{2})\b");
            var year = yearMatch.Success ? yearMatch.Groups[1].Value : "2024";
            var author = "";
            var title = clean;

            if (yearMatch.Success && yearMatch.Index > 2)
            {
                author = clean[..yearMatch.Index].Trim(' ', '(', '.', ',');
                var rest = clean[(yearMatch.Index + yearMatch.Length)..].Trim(' ', ')', '.', ',');
                var dotIdx = rest.IndexOf('.');
                title = dotIdx > 4 ? rest[..dotIdx].Trim() : rest;
            }
            else
            {
                var firstDot = clean.IndexOf('.');
                if (firstDot > 2 && firstDot < 80)
                {
                    author = clean[..firstDot].Trim();
                    title = clean[(firstDot + 1)..].Trim();
                }
            }

            if (title.Length > 180) title = title[..180];
            if (entries.Any(e => string.Equals(e.Title, title, StringComparison.OrdinalIgnoreCase) &&
                                 string.Equals(e.Author, author, StringComparison.OrdinalIgnoreCase)))
                continue;

            var doiMatch = Regex.Match(clean, @"https?://\S+");
            entries.Add(new BibEntry(
                Key: $"src{idx++}",
                EntryType: "article",
                Author: string.IsNullOrWhiteSpace(author) ? "Author" : author,
                Title: string.IsNullOrWhiteSpace(title) ? clean : title,
                Year: year,
                DoiOrUrl: doiMatch.Success ? doiMatch.Value.TrimEnd('.') : ""));
        }

        return new CitationDocumentState(style, entries.ToArray());
    }
}
