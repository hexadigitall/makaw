using System.Globalization;
using System.Net;
using System.Text;

namespace Makaw.Desktop.Platform;

internal sealed record InsertElementTemplate(
    string Id,
    string Category,
    string Title,
    string Description,
    string TargetTool,
    Func<string, string> BuildContent);

/// <summary>
/// Provides self-contained visual, structural, interactive, and analytical Insert Studio elements
/// (SVG diagrams, charts, QR/barcodes, forms/chips, page/section breaks, citations/endnotes,
/// live Excel Pivot/Sparkline generators, Slides components, and LaTeX academic environments)
/// rendered natively by Makaw without external network dependencies.
/// </summary>
internal static class FolioInsertElementsService
{
    internal static IReadOnlyList<InsertElementTemplate> GetTemplatesForTool(string targetTool) =>
        AllTemplates.Where(t => string.Equals(t.TargetTool, targetTool, StringComparison.OrdinalIgnoreCase)).ToArray();

    internal static readonly IReadOnlyList<InsertElementTemplate> AllTemplates =
    [
        // ---------------- Docs Pro Elements ----------------
        new("docs-flowchart", "Diagrams & SmartArt", "Flowchart Diagram (SVG)",
            "Decision flowchart (Start -> Decision -> Path A / Path B -> Complete).", "docs",
            p => BuildFlowchartSvg(string.IsNullOrWhiteSpace(p) ? "Workflow Flowchart" : p)),

        new("docs-smartart", "Diagrams & SmartArt", "SmartArt Cycle Diagram (SVG)",
            "Four-stage continuous cycle diagram (Plan / Build / Verify / Ship).", "docs",
            _ => BuildSmartArtCycleSvg()),

        new("docs-shape-callout", "Shapes & Lines", "Shape & Callout Banner (SVG)",
            "Styled rounded shape box with accent bar and customizable callout title.", "docs",
            p => BuildCalloutShapeSvg(string.IsNullOrWhiteSpace(p) ? "Key Architecture Highlight" : p)),

        new("docs-arrow-connector", "Shapes & Lines", "Directional Arrows & Process Line (SVG)",
            "Linear 3-stage connector flow with directional arrowheads.", "docs",
            p => BuildProcessArrowsSvg(string.IsNullOrWhiteSpace(p) ? "Input -> Transform -> Verified Output" : p)),

        new("docs-bar-chart", "Charts & Sparklines", "Bar Chart & Graph (SVG)",
            "Vector column chart with axes, gridlines, and labeled Q1-Q4 values.", "docs",
            p => BuildBarChartSvg(string.IsNullOrWhiteSpace(p) ? "Quarterly Performance" : p)),

        new("docs-sparkline", "Charts & Sparklines", "Sparkline Trend Visual (SVG)",
            "Compact vector polyline and area sparkline trend chart.", "docs",
            _ => BuildSparklineSvg()),

        new("docs-wordart", "Shapes & Lines", "WordArt Banner Heading (SVG)",
            "Stylized gradient typographic WordArt display banner.", "docs",
            p => BuildWordArtSvg(string.IsNullOrWhiteSpace(p) ? "EXECUTIVE REPORT" : p)),

        new("docs-qr-code", "Codes & Stamps", "QR Code Visual (SVG)",
            "Deterministic vector QR code generated from any URL or label.", "docs",
            p => BuildDeterministicQrSvg(string.IsNullOrWhiteSpace(p) ? "https://makaw.hexadigitall.com" : p)),

        new("docs-barcode", "Codes & Stamps", "Code Barcode (SVG)",
            "Vector striped barcode with human-readable identifier label.", "docs",
            p => BuildBarcodeSvg(string.IsNullOrWhiteSpace(p) ? "MAKAW-3150-DOC" : p)),

        new("docs-watermark", "Pages & Layout", "Confidential / Draft Watermark (SVG)",
            "Diagonal vector watermark banner block (DRAFT / CONFIDENTIAL).", "docs",
            p => BuildWatermarkSvg(string.IsNullOrWhiteSpace(p) ? "CONFIDENTIAL DRAFT" : p.ToUpperInvariant())),

        new("docs-blank-page", "Pages & Layout", "Blank Page",
            "Inserts two clean page breaks enclosing a dedicated blank page.", "docs",
            _ => "<!-- pagebreak -->\n\n&nbsp;\n\n<!-- pagebreak -->"),

        new("docs-section-break", "Pages & Layout", "Section / Column Break",
            "Horizontal rule and new section heading boundary.", "docs",
            p => $"---\n\n## {(string.IsNullOrWhiteSpace(p) ? "New Section" : p)}\n\nParagraph text for the new section."),

        new("docs-textbox", "Shapes & Lines", "Text Box / Callout Block",
            "Styled Markdown blockquote callout container.", "docs",
            p => $"> **Text Box Callout**\n> {(string.IsNullOrWhiteSpace(p) ? "Important summary, definition, or boxed takeaway." : p)}"),

        new("docs-signature", "Forms & Signatures", "Signature Line",
            "Formatted signature rule with name, role, and today's ISO date.", "docs",
            p => $"\n________________________________________\n**Signature:** {(string.IsNullOrWhiteSpace(p) ? "Authorized Signatory" : p)} · **Date:** {DateTime.Now:yyyy-MM-dd}"),

        new("docs-datetime", "Codes & Stamps", "Date & Time Stamp",
            "Current localized timestamp.", "docs",
            _ => $"**Timestamp:** {DateTime.Now:MMMM d, yyyy · HH:mm}"),

        new("docs-caption-xref", "Citations & Reference", "Caption, Bookmark & Cross-Reference",
            "Numbered figure/table caption with anchor bookmark and internal link.", "docs",
            p => $"<!-- bookmark: fig-1 -->\n*Figure 1: {(string.IsNullOrWhiteSpace(p) ? "Empirical summary of system throughput." : p)}* ([Jump to Figure 1](#fig-1))"),

        new("docs-endnotes-index", "Citations & Reference", "Endnotes & Index Section",
            "Appends structured Endnotes list and alphabetical Index block.", "docs",
            _ => "## Endnotes\n1. Supporting methodological note and primary archival source.\n2. Cross-checked empirical measurement variance bounds.\n\n## Index\n- **Architecture**, 1\n- **Methodology**, 2\n- **Results**, 3"),

        new("docs-smart-chips", "Interactive & Controls", "Interactive Checklist, Smart Chips & Controls",
            "Task checkboxes, @people mention chip, status pill, and selectable options.", "docs",
            p => $"- [ ] **Review & Sign-off** · @{(string.IsNullOrWhiteSpace(p) ? "Reviewer" : p)} · **[Status: In Review]**\n- [x] **Verification Passed** · **Dropdown Option:** `[Approve | Request Changes | Defer]`"),

        // ---------------- Sheets Elements ----------------
        new("sheets-checkbox", "Interactive Controls", "Interactive Checkbox (Unchecked)",
            "Inserts an actionable checklist marker box (☐) into the selected cell.", "sheets",
            _ => "☐ Pending"),

        new("sheets-checked", "Interactive Controls", "Interactive Checkbox (Checked)",
            "Inserts a completed marker box (☑) into the selected cell.", "sheets",
            _ => "☑ Approved"),

        new("sheets-datetime", "Stamps & Chips", "Date & Time Stamp",
            "Inserts today's exact ISO timestamp into the selected cell.", "sheets",
            _ => DateTime.Now.ToString("yyyy-MM-dd HH:mm")),

        new("sheets-smart-chip", "Stamps & Chips", "People / Status Smart Chip",
            "Inserts a structured owner/status chip label.", "sheets",
            p => string.IsNullOrWhiteSpace(p) ? "@Owner · [Verified]" : $"@{p} · [Verified]"),

        new("sheets-kpi-block", "Tables & Functions", "KPI Summary Formula Block",
            "Inserts a 4-row Summary block with live SUM, AVERAGE, MAX, and IF formulas.", "sheets",
            _ => "| Metric | Formula |\n| --- | --- |\n| Total | =SUM(B2:B10) |\n| Average | =AVERAGE(B2:B10) |\n| Status | =IF(SUM(B2:B10)>0, \"Active\", \"Empty\") |"),

        new("sheets-vlookup", "Tables & Functions", "Lookup Formula (VLOOKUP)",
            "Inserts an editable VLOOKUP formula template.", "sheets",
            _ => "=VLOOKUP(A2, A2:C10, 2, FALSE)"),

        new("sheets-slicer-filter", "Pivot & Slicers", "Slicer / Criteria Summary Block",
            "Inserts category filter cell + live COUNTIF and SUMIF formulas.", "sheets",
            p =>
            {
                var cat = string.IsNullOrWhiteSpace(p) ? "North" : p;
                return $"| Slicer Filter | Count | Total Sales |\n| --- | --- | --- |\n| {cat} | =COUNTIF(A2:A20, \"{cat}\") | =SUMIF(A2:A20, \"{cat}\", B2:B20) |";
            }),

        // ---------------- Slides Elements ----------------
        new("slides-flowchart", "Diagrams & SmartArt", "Process Flowchart Steps",
            "Inserts a clear 4-stage visual workflow progression onto the slide.", "slides",
            _ => "[1. Discover] → [2. Design] → [3. Build] → [4. Verify]\n- Clear ownership & exit gate per stage"),

        new("slides-two-col", "Layout & Comparison", "Two-Column Pros / Cons Comparison",
            "Inserts balanced left and right comparison points (`Right:` marker).", "slides",
            _ => "## Strength & Throughput\n- Low-latency execution path\n- Deterministic offline rendering\nRight:\n## Trade-offs & Mitigations\n- Validate boundary inputs early\n- Automate regression checks"),

        new("slides-chart-table", "Charts & Data", "Data Comparison Table",
            "Inserts a formatted 3-column metrics comparison block.", "slides",
            _ => "| Quarter | Target | Actual | Variance |\n| Q1 | $120K | $132K | +10.0% |\n| Q2 | $140K | $148K | +5.7% |"),

        new("slides-code-block", "Code & Technical", "Code Snippet Block",
            "Inserts a fenced code block formatted cleanly on slide canvas.", "slides",
            _ => "```python\ndef healthcheck(status: int) -> bool:\n    return 200 <= status < 300\n```"),

        new("slides-action-link", "Interactive & Media", "Action Button / Hyperlink",
            "Inserts an actionable hyperlink reference.", "slides",
            p => string.IsNullOrWhiteSpace(p) ? "[Open Specification](https://makaw.hexadigitall.com)" : $"[Open Resource]({p})"),

        new("slides-checklist", "Interactive & Media", "Interactive Agenda Checklist",
            "Inserts checkable action items.", "slides",
            _ => "☑ Problem & Hypothesis\n☐ Empirical Benchmark Results\n☐ Deployment Checklist"),

        new("slides-datetime", "Stamps & Notes", "Date & Author Stamp",
            "Adds presenter date & timestamp.", "slides",
            p => $"Presented {(string.IsNullOrWhiteSpace(p) ? "" : "by " + p + " · ")}{DateTime.Now:MMMM d, yyyy}"),

        new("slides-notes-template", "Stamps & Notes", "Structured Speaker Notes Template",
            "Populates Hook / Evidence / Transition cues in Speaker Notes.", "slides",
            _ => "HOOK: Open with the core operational bottleneck.\nEVIDENCE: Walk row-by-row through measured latency and accuracy gains.\nTRANSITION: Bridge to deployment safeguards on the next slide."),
    ];

    internal static string BuildPivotSummarySheet(SpreadsheetWorkbook wb, int sourceSheetIndex)
    {
        var srcIdx = Math.Clamp(sourceSheetIndex, 0, Math.Max(0, wb.Sheets.Count - 1));
        var src = wb.Sheets[srcIdx];
        var maxRow = 1;
        var maxCol = 1;
        foreach (var key in src.RawInputs.Keys)
        {
            if (key.Row <= 200 && key.Col <= 26)
            {
                if (key.Row > maxRow) maxRow = key.Row;
                if (key.Col > maxCol) maxCol = key.Col;
            }
        }

        // Find first non-empty text category column & first numeric value column
        var catCol = 1;
        var valCol = 2;
        for (var c = 1; c <= maxCol; c++)
        {
            var probe = src.GetRaw(2, c);
            if (!string.IsNullOrWhiteSpace(probe) && !double.TryParse(probe, NumberStyles.Any, CultureInfo.InvariantCulture, out _))
            {
                catCol = c;
                break;
            }
        }
        for (var c = 1; c <= maxCol; c++)
        {
            if (c == catCol) continue;
            var disp = src.GetDisplay(2, c).Replace("$", "").Replace(",", "").Trim();
            if (double.TryParse(disp, NumberStyles.Any, CultureInfo.InvariantCulture, out _))
            {
                valCol = c;
                break;
            }
        }

        var categories = new List<string>();
        var lastDataRow = 1;
        for (var r = 2; r <= maxRow; r++)
        {
            var v = src.GetDisplay(r, catCol).Trim();
            if (string.IsNullOrEmpty(v)) continue;
            if (v.Contains("total", StringComparison.OrdinalIgnoreCase)) continue;
            lastDataRow = r;
            if (!categories.Any(x => string.Equals(x, v, StringComparison.OrdinalIgnoreCase)))
                categories.Add(v);
        }
        if (categories.Count == 0)
        {
            categories.Add("Category A");
            lastDataRow = Math.Max(2, maxRow);
        }

        var pivotName = "Pivot Summary";
        var suffix = 2;
        while (wb.Sheets.Any(s => string.Equals(s.Name, pivotName, StringComparison.OrdinalIgnoreCase)))
            pivotName = $"Pivot Summary {suffix++}";

        var srcQuoted = src.Name.Replace("'", "''");
        var catLetter = SpreadsheetWorkbook.ColumnName(catCol);
        var valLetter = SpreadsheetWorkbook.ColumnName(valCol);
        var catHeader = string.IsNullOrWhiteSpace(src.GetDisplay(1, catCol)) ? "Category" : src.GetDisplay(1, catCol);
        var valHeader = string.IsNullOrWhiteSpace(src.GetDisplay(1, valCol)) ? "Value" : src.GetDisplay(1, valCol);

        var pivot = new SpreadsheetSheet(pivotName, Math.Max(25, categories.Count + 6), 10);
        string[] headers = [catHeader, "Count", $"Total {valHeader}", $"Average {valHeader}", "Share %"];
        for (var c = 0; c < headers.Length; c++)
        {
            pivot.RawInputs[(1, c + 1)] = headers[c];
            pivot.CellStyles[(1, c + 1)] = new SheetCellStyle(Bold: true);
        }

        var totalTargetRow = categories.Count + 2;
        for (var i = 0; i < categories.Count; i++)
        {
            var r = i + 2;
            pivot.RawInputs[(r, 1)] = categories[i];
            pivot.RawInputs[(r, 2)] = $"=COUNTIF('{srcQuoted}'!{catLetter}$2:{catLetter}${lastDataRow}, A{r})";
            pivot.RawInputs[(r, 3)] = $"=SUMIF('{srcQuoted}'!{catLetter}$2:{catLetter}${lastDataRow}, A{r}, '{srcQuoted}'!{valLetter}$2:{valLetter}${lastDataRow})";
            pivot.RawInputs[(r, 4)] = $"=AVERAGEIF('{srcQuoted}'!{catLetter}$2:{catLetter}${lastDataRow}, A{r}, '{srcQuoted}'!{valLetter}$2:{valLetter}${lastDataRow})";
            pivot.RawInputs[(r, 5)] = $"=IF(C${totalTargetRow}=0, 0, C{r}/C${totalTargetRow})";
            pivot.CellStyles[(r, 5)] = new SheetCellStyle(NumberFormat: SheetNumberFormat.Percent);
        }

        var lastCatRow = categories.Count + 1;
        pivot.RawInputs[(totalTargetRow, 1)] = "Grand Total";
        pivot.RawInputs[(totalTargetRow, 2)] = $"=SUM(B2:B{lastCatRow})";
        pivot.RawInputs[(totalTargetRow, 3)] = $"=SUM(C2:C{lastCatRow})";
        pivot.RawInputs[(totalTargetRow, 4)] = $"=AVERAGE(D2:D{lastCatRow})";
        pivot.RawInputs[(totalTargetRow, 5)] = $"=SUM(E2:E{lastCatRow})";
        for (var c = 1; c <= 5; c++)
        {
            pivot.CellStyles[(totalTargetRow, c)] = new SheetCellStyle(
                Bold: true,
                NumberFormat: c == 5 ? SheetNumberFormat.Percent : SheetNumberFormat.General);
        }

        wb.Sheets.Add(pivot);
        wb.EvaluateAll();
        return pivotName;
    }

    internal static int InsertSparklinesAndBars(SpreadsheetSheet sheet)
    {
        var maxRow = 1;
        var maxCol = 1;
        foreach (var k in sheet.RawInputs.Keys)
        {
            if (k.Row <= 200 && k.Col <= 30)
            {
                if (k.Row > maxRow) maxRow = k.Row;
                if (k.Col > maxCol) maxCol = k.Col;
            }
        }

        var sparkCol = maxCol + 1;
        var barCol = maxCol + 2;
        if (barCol > sheet.ColumnCount) sheet.ColumnCount = barCol + 2;

        sheet.RawInputs[(1, sparkCol)] = "Trend Sparkline";
        sheet.RawInputs[(1, barCol)] = "Visual Chart Bar";
        sheet.CellStyles[(1, sparkCol)] = new SheetCellStyle(Bold: true);
        sheet.CellStyles[(1, barCol)] = new SheetCellStyle(Bold: true);

        const string blocks = "▁▂▃▄▅▆▇█";
        var rowSeries = new List<(int Row, List<double> Values)>();
        var globalMax = 0.0;
        for (var r = 2; r <= maxRow; r++)
        {
            var vals = new List<double>();
            for (var c = 1; c <= maxCol; c++)
            {
                var disp = sheet.GetDisplay(r, c).Replace("$", "").Replace(",", "").Replace("%", "").Trim();
                if (double.TryParse(disp, NumberStyles.Any, CultureInfo.InvariantCulture, out var num))
                {
                    vals.Add(num);
                    if (Math.Abs(num) > globalMax) globalMax = Math.Abs(num);
                }
            }
            if (vals.Count > 0) rowSeries.Add((r, vals));
        }

        if (globalMax <= 0) globalMax = 1.0;
        var updated = 0;
        foreach (var (r, vals) in rowSeries)
        {
            var minV = vals.Min();
            var span = Math.Max(1e-9, vals.Max() - minV);
            var sparkSb = new StringBuilder(vals.Count);
            foreach (var v in vals)
            {
                var idx = vals.Count == 1
                    ? (int)Math.Clamp(Math.Round((Math.Abs(v) / globalMax) * (blocks.Length - 1)), 0, blocks.Length - 1)
                    : (int)Math.Clamp(Math.Round(((v - minV) / span) * (blocks.Length - 1)), 0, blocks.Length - 1);
                sparkSb.Append(blocks[idx]);
            }
            var lead = Math.Abs(vals[0]);
            var filled = (int)Math.Clamp(Math.Round((lead / globalMax) * 10), 1, 10);
            var bar = new string('█', filled) + new string('░', 10 - filled);
            sheet.RawInputs[(r, sparkCol)] = sparkSb.ToString();
            sheet.RawInputs[(r, barCol)] = bar;
            updated++;
        }
        return updated;
    }

    // ---------------- Self-Contained Vector SVG Builders ----------------

    private static string BuildFlowchartSvg(string label)
    {
        var t = WebUtility.HtmlEncode(label.Length > 36 ? label[..36] : label);
        return
            $"""
            <svg viewBox="0 0 540 210" xmlns="http://www.w3.org/2000/svg">
              <title>{t}</title>
              <rect x="20" y="75" width="95" height="44" rx="22" fill="#eff6ff" stroke="#2563eb" stroke-width="2" />
              <text x="67" y="102" text-anchor="middle" font-family="Segoe UI, sans-serif" font-size="13" font-weight="600" fill="#1e3a8a">Start</text>
              <line x1="115" y1="97" x2="158" y2="97" stroke="#475569" stroke-width="2" />
              <polygon points="158,92 168,97 158,102" fill="#475569" />
              <polygon points="232,52 294,97 232,142 170,97" fill="#fef3c7" stroke="#d97706" stroke-width="2" />
              <text x="232" y="101" text-anchor="middle" font-family="Segoe UI, sans-serif" font-size="12" font-weight="600" fill="#92400e">Validate?</text>
              <line x1="294" y1="97" x2="352" y2="97" stroke="#059669" stroke-width="2" />
              <polygon points="352,92 362,97 352,102" fill="#059669" />
              <text x="322" y="88" text-anchor="middle" font-family="Segoe UI, sans-serif" font-size="11" fill="#065f46">Yes</text>
              <rect x="364" y="75" width="146" height="44" rx="8" fill="#ecfdf5" stroke="#059669" stroke-width="2" />
              <text x="437" y="102" text-anchor="middle" font-family="Segoe UI, sans-serif" font-size="13" font-weight="600" fill="#065f46">Execute &amp; Save</text>
              <line x1="232" y1="142" x2="232" y2="176" stroke="#dc2626" stroke-width="2" />
              <line x1="232" y1="176" x2="362" y2="176" stroke="#dc2626" stroke-width="2" />
              <rect x="364" y="156" width="146" height="38" rx="8" fill="#fef2f2" stroke="#dc2626" stroke-width="2" />
              <text x="437" y="180" text-anchor="middle" font-family="Segoe UI, sans-serif" font-size="12" font-weight="600" fill="#991b1b">No: Report Error</text>
            </svg>
            """;
    }

    private static string BuildSmartArtCycleSvg() =>
        """
        <svg viewBox="0 0 460 220" xmlns="http://www.w3.org/2000/svg">
          <title>Continuous Delivery Cycle (SmartArt)</title>
          <circle cx="230" cy="110" r="68" fill="none" stroke="#cbd5e1" stroke-width="4" stroke-dasharray="8 6" />
          <rect x="170" y="16" width="120" height="36" rx="18" fill="#2563eb" />
          <text x="230" y="39" text-anchor="middle" font-family="Segoe UI, sans-serif" font-size="13" font-weight="600" fill="#ffffff">1. Plan</text>
          <rect x="318" y="92" width="120" height="36" rx="18" fill="#0891b2" />
          <text x="378" y="115" text-anchor="middle" font-family="Segoe UI, sans-serif" font-size="13" font-weight="600" fill="#ffffff">2. Build</text>
          <rect x="170" y="168" width="120" height="36" rx="18" fill="#059669" />
          <text x="230" y="191" text-anchor="middle" font-family="Segoe UI, sans-serif" font-size="13" font-weight="600" fill="#ffffff">3. Verify</text>
          <rect x="22" y="92" width="120" height="36" rx="18" fill="#7c3aed" />
          <text x="82" y="115" text-anchor="middle" font-family="Segoe UI, sans-serif" font-size="13" font-weight="600" fill="#ffffff">4. Ship</text>
        </svg>
        """;

    private static string BuildCalloutShapeSvg(string title)
    {
        var t = WebUtility.HtmlEncode(title.Length > 48 ? title[..48] : title);
        return
            $"""
            <svg viewBox="0 0 500 96" xmlns="http://www.w3.org/2000/svg">
              <title>{t}</title>
              <rect x="8" y="8" width="484" height="80" rx="12" fill="#f8fafc" stroke="#2563eb" stroke-width="2" />
              <rect x="8" y="8" width="10" height="80" rx="4" fill="#2563eb" />
              <text x="32" y="40" font-family="Segoe UI, sans-serif" font-size="16" font-weight="700" fill="#0f172a">{t}</text>
              <text x="32" y="64" font-family="Segoe UI, sans-serif" font-size="12.5" fill="#475569">Structured callout shape with accent bar and concise key point.</text>
            </svg>
            """;
    }

    private static string BuildProcessArrowsSvg(string stepsText)
    {
        var parts = stepsText.Split(["->", "→"], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
        var s1 = WebUtility.HtmlEncode(parts.Length > 0 ? parts[0] : "Input");
        var s2 = WebUtility.HtmlEncode(parts.Length > 1 ? parts[1] : "Process");
        var s3 = WebUtility.HtmlEncode(parts.Length > 2 ? parts[2] : "Output");
        return
            $"""
            <svg viewBox="0 0 540 88" xmlns="http://www.w3.org/2000/svg">
              <title>Directional Process Flow</title>
              <rect x="14" y="20" width="136" height="46" rx="8" fill="#e0f2fe" stroke="#0284c7" stroke-width="2" />
              <text x="82" y="48" text-anchor="middle" font-family="Segoe UI, sans-serif" font-size="13" font-weight="600" fill="#0c4a6e">{s1}</text>
              <line x1="154" y1="43" x2="192" y2="43" stroke="#0284c7" stroke-width="3" />
              <polygon points="190,36 204,43 190,50" fill="#0284c7" />
              <rect x="206" y="20" width="136" height="46" rx="8" fill="#dbeafe" stroke="#2563eb" stroke-width="2" />
              <text x="274" y="48" text-anchor="middle" font-family="Segoe UI, sans-serif" font-size="13" font-weight="600" fill="#1e3a8a">{s2}</text>
              <line x1="346" y1="43" x2="384" y2="43" stroke="#2563eb" stroke-width="3" />
              <polygon points="382,36 396,43 382,50" fill="#2563eb" />
              <rect x="398" y="20" width="128" height="46" rx="8" fill="#dcfce7" stroke="#16a34a" stroke-width="2" />
              <text x="462" y="48" text-anchor="middle" font-family="Segoe UI, sans-serif" font-size="13" font-weight="600" fill="#14532d">{s3}</text>
            </svg>
            """;
    }

    private static string BuildBarChartSvg(string title)
    {
        var t = WebUtility.HtmlEncode(title.Length > 42 ? title[..42] : title);
        return
            $"""
            <svg viewBox="0 0 480 230" xmlns="http://www.w3.org/2000/svg">
              <title>{t}</title>
              <text x="240" y="24" text-anchor="middle" font-family="Segoe UI, sans-serif" font-size="15" font-weight="700" fill="#0f172a">{t}</text>
              <line x1="56" y1="44" x2="56" y2="190" stroke="#64748b" stroke-width="1.5" />
              <line x1="56" y1="190" x2="444" y2="190" stroke="#64748b" stroke-width="1.5" />
              <line x1="56" y1="140" x2="444" y2="140" stroke="#e2e8f0" stroke-width="1" />
              <line x1="56" y1="90" x2="444" y2="90" stroke="#e2e8f0" stroke-width="1" />
              <rect x="88" y="106" width="56" height="84" rx="4" fill="#3b82f6" />
              <text x="116" y="99" text-anchor="middle" font-family="Segoe UI, sans-serif" font-size="12" font-weight="600" fill="#1e3a8a">68</text>
              <text x="116" y="210" text-anchor="middle" font-family="Segoe UI, sans-serif" font-size="12" fill="#334155">Q1</text>
              <rect x="178" y="84" width="56" height="106" rx="4" fill="#2563eb" />
              <text x="206" y="77" text-anchor="middle" font-family="Segoe UI, sans-serif" font-size="12" font-weight="600" fill="#1e3a8a">84</text>
              <text x="206" y="210" text-anchor="middle" font-family="Segoe UI, sans-serif" font-size="12" fill="#334155">Q2</text>
              <rect x="268" y="66" width="56" height="124" rx="4" fill="#0ea5e9" />
              <text x="296" y="59" text-anchor="middle" font-family="Segoe UI, sans-serif" font-size="12" font-weight="600" fill="#0c4a6e">96</text>
              <text x="296" y="210" text-anchor="middle" font-family="Segoe UI, sans-serif" font-size="12" fill="#334155">Q3</text>
              <rect x="358" y="50" width="56" height="140" rx="4" fill="#10b981" />
              <text x="386" y="43" text-anchor="middle" font-family="Segoe UI, sans-serif" font-size="12" font-weight="600" fill="#065f46">112</text>
              <text x="386" y="210" text-anchor="middle" font-family="Segoe UI, sans-serif" font-size="12" fill="#334155">Q4</text>
            </svg>
            """;
    }

    private static string BuildSparklineSvg() =>
        """
        <svg viewBox="0 0 360 90" xmlns="http://www.w3.org/2000/svg">
          <title>Inline Trend Sparkline (+38% YoY)</title>
          <rect x="4" y="4" width="352" height="82" rx="8" fill="#f8fafc" stroke="#cbd5e1" stroke-width="1" />
          <polyline points="20,66 64,58 108,62 152,44 196,49 240,30 284,26 334,16" fill="none" stroke="#2563eb" stroke-width="3" stroke-linecap="round" stroke-linejoin="round" />
          <circle cx="334" cy="16" r="4.5" fill="#10b981" />
          <text x="20" y="24" font-family="Segoe UI, sans-serif" font-size="12" font-weight="600" fill="#0f172a">Trend Sparkline (+38%)</text>
        </svg>
        """;

    private static string BuildWordArtSvg(string text)
    {
        var t = WebUtility.HtmlEncode(text.Length > 28 ? text[..28] : text);
        return
            $"""
            <svg viewBox="0 0 520 74" xmlns="http://www.w3.org/2000/svg">
              <title>WordArt: {t}</title>
              <defs>
                <linearGradient id="waGrad" x1="0" y1="0" x2="1" y2="0">
                  <stop offset="0%" stop-color="#1d4ed8" />
                  <stop offset="50%" stop-color="#0891b2" />
                  <stop offset="100%" stop-color="#059669" />
                </linearGradient>
              </defs>
              <text x="260" y="50" text-anchor="middle" font-family="Segoe UI, Georgia, sans-serif" font-size="34" font-weight="800" letter-spacing="2" fill="url(#waGrad)">{t}</text>
            </svg>
            """;
    }

    private static string BuildDeterministicQrSvg(string payload)
    {
        const int n = 21;
        const int cell = 8;
        const int pad = 16;
        var grid = new bool[n, n];

        void Finder(int ox, int oy)
        {
            for (var r = 0; r < 7; r++)
            for (var c = 0; c < 7; c++)
            {
                var border = r == 0 || r == 6 || c == 0 || c == 6;
                var core = r is >= 2 and <= 4 && c is >= 2 and <= 4;
                grid[oy + r, ox + c] = border || core;
            }
        }
        Finder(0, 0);
        Finder(n - 7, 0);
        Finder(0, n - 7);

        var seed = 2166136261u;
        foreach (var ch in payload) seed = (seed ^ ch) * 16777619u;
        for (var r = 0; r < n; r++)
        for (var c = 0; c < n; c++)
        {
            if ((r < 8 && c < 8) || (r < 8 && c >= n - 8) || (r >= n - 8 && c < 8)) continue;
            seed ^= seed << 13;
            seed ^= seed >> 17;
            seed ^= seed << 5;
            grid[r, c] = (seed & 1) == 1;
        }

        var dim = n * cell + pad * 2;
        var safeLabel = WebUtility.HtmlEncode(payload.Length > 42 ? payload[..42] + "..." : payload);
        var sb = new StringBuilder();
        sb.AppendLine($"""<svg viewBox="0 0 {dim} {dim + 22}" xmlns="http://www.w3.org/2000/svg">""");
        sb.AppendLine($"""  <title>QR Code: {safeLabel}</title>""");
        sb.AppendLine($"""  <rect x="0" y="0" width="{dim}" height="{dim + 22}" rx="8" fill="#ffffff" stroke="#cbd5e1" />""");
        for (var r = 0; r < n; r++)
        for (var c = 0; c < n; c++)
        {
            if (grid[r, c])
                sb.AppendLine($"""  <rect x="{pad + c * cell}" y="{pad + r * cell}" width="{cell}" height="{cell}" fill="#0f172a" />""");
        }
        sb.AppendLine($"""  <text x="{dim / 2}" y="{dim + 12}" text-anchor="middle" font-family="Consolas, monospace" font-size="10" fill="#475569">{safeLabel}</text>""");
        sb.Append("</svg>");
        return sb.ToString();
    }

    private static string BuildBarcodeSvg(string codeText)
    {
        var safe = WebUtility.HtmlEncode(codeText.Length > 28 ? codeText[..28] : codeText);
        var sb = new StringBuilder();
        sb.AppendLine("""<svg viewBox="0 0 320 96" xmlns="http://www.w3.org/2000/svg">""");
        sb.AppendLine($"""  <title>Barcode: {safe}</title>""");
        sb.AppendLine("""  <rect x="0" y="0" width="320" height="96" rx="6" fill="#ffffff" stroke="#cbd5e1" />""");
        var x = 24;
        foreach (var ch in safe)
        {
            var bits = ((int)ch * 7 + 5) & 0x3F;
            for (var b = 0; b < 5 && x < 294; b++)
            {
                var w = ((bits >> b) & 1) == 1 ? 4 : 2;
                if ((b & 1) == 0) sb.AppendLine($"""  <rect x="{x}" y="14" width="{w}" height="54" fill="#0f172a" />""");
                x += w + 2;
            }
        }
        sb.AppendLine($"""  <text x="160" y="84" text-anchor="middle" font-family="Consolas, monospace" font-size="12" font-weight="600" fill="#0f172a">{safe}</text>""");
        sb.Append("</svg>");
        return sb.ToString();
    }

    private static string BuildWatermarkSvg(string stamp)
    {
        var s = WebUtility.HtmlEncode(stamp.Length > 24 ? stamp[..24] : stamp);
        return
            $"""
            <svg viewBox="0 0 460 110" xmlns="http://www.w3.org/2000/svg">
              <title>Watermark: {s}</title>
              <g transform="rotate(-8 230 55)" opacity="0.28">
                <rect x="70" y="25" width="320" height="60" rx="8" fill="none" stroke="#dc2626" stroke-width="3" />
                <text x="230" y="65" text-anchor="middle" font-family="Segoe UI, sans-serif" font-size="28" font-weight="800" letter-spacing="4" fill="#dc2626">{s}</text>
              </g>
            </svg>
            """;
    }
}
