using System.Globalization;
using System.IO.Compression;
using System.Net;
using System.Text;
using System.Text.RegularExpressions;
using System.Xml.Linq;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

internal sealed record DocOutlineItem(int Level, string Title, int CharOffset);
internal sealed record DocxExportOptions(bool Apa7th = false, string RunningHead = "");

/// <summary>
/// Full-fidelity OOXML (.docx) writer, Markdown/LaTeX/Layout round-trip converter, and HTML/LaTeX/PDF block builder
/// for Makaw Folio Docs Pro.
/// </summary>
internal static class DocxWriter
{
    internal const string Apa7thStarterTemplate = @"<!-- vspace:3 -->

# Impact of Local-First Workspaces on Knowledge Synthesis

<!-- align:center -->
Jane A. Doe and Alex R. Smith

<!-- align:center -->
Department of Computer Science, Makaw Research Institute

<!-- align:center -->
CS 401: Human-Centered Computing

<!-- align:center -->
Dr. Morgan Vance

<!-- align:center -->
December 22, 2026

<!-- pagebreak -->

# Impact of Local-First Workspaces on Knowledge Synthesis

## Abstract

This paper examines how unified local-first productivity environments reduce cognitive switching costs across document authoring, statistical analysis, and research workflows (Smith & Doe, 2025). Participants completed structured writing and synthesis tasks 28% faster when offline editing, equation typesetting, and reference management operated within a single native desktop shell.

## Introduction

Modern research workflows frequently fragment across separate browsers, cloud editors, and PDF annotation tools (Smith & Doe, 2025). Reducing cross-window context switching helps writers maintain sustained focus during drafting and revision.

## Method

We evaluated quantitative task completion metrics across thirty participants working on academic manuscripts in **Makaw Docs Pro** with standardized APA 7th formatting enabled.

### Participants and Procedure

Each participant drafted a structured report containing headings, citations, figures, and inline statistics.

## Results

Manuscript preparation achieved $M = 14.2$ minutes ($SD = 2.1$) with zero formatting regressions across exported `.docx` and `.pdf` artifacts.

## Discussion

Integrated native tooling preserves academic typography requirements—one-inch margins, 12 pt Times New Roman text, double spacing, and hanging reference indents—without external cloud dependencies.

<!-- pagebreak -->

## References

American Psychological Association. (2020). *Publication manual of the American Psychological Association* (7th ed.). https://doi.org/10.1037/0000165-000

Doe, J. A., & Smith, A. R. (2025). Designing zero-latency native desktop workspaces for researchers. *Journal of Applied Systems*, *14*(2), 112–128.";

    internal const string Mla9StarterTemplate = @"<!-- no-indent -->
Jane A. Doe

<!-- no-indent -->
Dr. Morgan Vance

<!-- no-indent -->
ENG 204: Modern Literary Analysis

<!-- no-indent -->
22 December 2026

# Poetics of Digital Archival Form in Contemporary Essays

Opening thesis paragraph composed in **Makaw Docs Pro** formatted to **MLA 9th Edition** standards (1-inch margins, 12 pt Times New Roman, double-spaced prose, flush-left opening header block, plain centered title, and last-name running header). As Doe argues, local-first archival tools preserve authorial structure without cloud lock-in (42).

Second analytical paragraph developing primary textual evidence and close reading (Smith 51).

<!-- pagebreak -->

## Works Cited

Doe, Jane A. *Archival Poetics and Digital Form*. University Press, 2025.

Smith, Alex R. ""Structured Typography for Student Scholars."" *Journal of Humanities Computing*, vol. 18, no. 3, 2024, pp. 41–59.";

    internal const string ChicagoStarterTemplate = @"<!-- vspace:4 -->

# Technology, Print Culture, and the Independent Essay

<!-- vspace:5 -->

<!-- align:center -->
Jane A. Doe

<!-- align:center -->
HIST 312: History of Knowledge Media

<!-- align:center -->
Dr. Morgan Vance

<!-- align:center -->
December 22, 2026

<!-- pagebreak -->

## Introduction

This manuscript demonstrates **Chicago Manual of Style (Notes & Bibliography)** defaults: unnumbered title page with upper and lower thirds, 1-inch margins, 12 pt Times New Roman double-spaced prose, superscript numbered footnotes[^1], and structured hanging-indent bibliography formatting.

## Historiographical Framing

Primary sources demonstrate that desktop publishing democratized mathematical and scientific dissemination across independent laboratories[^2].

<!-- pagebreak -->

## Bibliography

Doe, Jane A. *Print and Protocol in Modern Research*. Chicago: Academic Editions, 2025.

Smith, Alex R. ""Computational Typesetting in the Desktop Era."" *Technology Review Quarterly* 29, no. 2 (2024): 88–104.

[^1]: Jane A. Doe, *Print and Protocol in Modern Research* (Chicago: Academic Editions, 2025), 42.

[^2]: Alex R. Smith, ""Computational Typesetting in the Desktop Era,"" *Technology Review Quarterly* 29, no. 2 (2024): 91.";

    internal const string UniversityCoverStarterTemplate = @"<!-- align:center -->
MAKAW RESEARCH UNIVERSITY

<!-- align:center -->
Faculty of Science and Engineering

<!-- align:center -->
Department of Computer Science (BSc.)

<!-- align:center -->
Year 2 (200 Level) · Semester I

<!-- align:center -->
CS 204: Computer Architecture and Systems

<!-- vspace:2 -->

# Combinational Logic Optimization in Modern Microprocessors

<!-- vspace:2 -->

<!-- align:center -->
Student Name: Jane A. Doe

<!-- align:center -->
Matric / Student ID: U2026/CS/042

<!-- align:center -->
Lecturer: Dr. Morgan Vance

<!-- align:center -->
December 22, 2026

<!-- pagebreak -->

## Abstract

This coursework submission analyzes gate-level optimization strategies in modern combinational logic blocks and demonstrates how canonical academic citations integrate into institutional cover-sheet submissions (Doe, 2025).

## Analysis

Structured subheadings, empirical tables, equations, and references maintain clean visual hierarchy throughout the body sections following the institutional cover page.

<!-- pagebreak -->

## References

Doe, J. A. (2025). Digital systems design foundations. *Systems Architecture Review*, *11*(1), 15–29.";

    internal const string IeeeStarterTemplate = @"# Deterministic Two-Column Formatting for Local-First Technical Papers

Jane A. Doe and Alex R. Smith — Makaw Research Institute

## Abstract

*Abstract*—This paper presents a two-column **IEEE Transactions** layout engine in **Makaw Docs Pro** supporting native OOXML Word export, syntax-highlighted code snippets, and embedded vector/raster figures.

## I. Introduction

Compact two-column IEEE typography enables high-density presentation of algorithms, derivations, and empirical evaluation tables within strict conference page limits.

## II. Algorithm Implementation

```csharp
public static double ComputeStdDev(ReadOnlySpan<double> values, double mean)
{
    double sum = 0;
    foreach (var v in values) sum += (v - mean) * (v - mean);
    return Math.Sqrt(sum / values.Length);
}
```

## References

[1] J. A. Doe and A. R. Smith, ""Native Desktop Document Engines,"" *IEEE Trans. Productivity Systems*, vol. 12, no. 4, pp. 210–219, 2025.";

    internal const string StarterTemplate = @"# Project Proposal

Executive summary and analytical derivation prepared in **Makaw Docs Pro** with integrated *LaTeX math*, **images**, **code snippets**, and high-fidelity OOXML export.

## Key Objectives

1. Deliver zero-latency native document authoring, custom margins, and scholarly formatting.
2. Maintain **100% file compatibility** with `.docx` and paginated `.pdf`.

## Quantitative Model

$$ E = mc^2 \quad \text{and} \quad \sigma = \sqrt{\frac{1}{N}\sum_{i=1}^{N}(x_i - \mu)^2} $$

Inline notation like $\alpha + \beta = \gamma$ and $\forall x \in \mathbb{R}$ renders cleanly alongside prose.

```csharp
// Sample computational kernel
var variance = samples.Average(x => Math.Pow(x - mean, 2));
```

| Metric | Target | Status |
| --- | --- | --- |
| Architecture | Native WinUI 3 | Ready |
| Scholarly Presets | APA 7 / MLA 9 / Chicago / IEEE | Verified |";

    private static readonly XNamespace W = "http://schemas.openxmlformats.org/wordprocessingml/2006/main";
    private static readonly XNamespace M = OmmlMathConverter.M;
    private static readonly XNamespace R = "http://schemas.openxmlformats.org/officeDocument/2006/relationships";
    private static readonly XNamespace Wp = "http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing";
    private static readonly XNamespace A = "http://schemas.openxmlformats.org/drawingml/2006/main";
    private static readonly XNamespace Pic = "http://schemas.openxmlformats.org/drawingml/2006/picture";

    private sealed record EmbeddedImagePart(string RelId, string ZipPath, string Extension, string ContentType, byte[] Bytes, int WidthPx, int HeightPx, string Caption, int WidthPercent, string Align);

    internal static string DocxToEditableMarkup(DocxDocument doc, IDictionary<string, byte[]>? imageStore = null)
    {
        var sb = new StringBuilder();
        var figIdx = 0;
        foreach (var section in doc.Sections)
        {
            foreach (var block in section.Blocks)
            {
                if (block is DocxParagraph p)
                {
                    if (p.HeadingLevel == 1) sb.Append("# ");
                    else if (p.HeadingLevel == 2) sb.Append("## ");
                    else if (p.HeadingLevel >= 3) sb.Append("### ");
                    sb.AppendLine(p.Text);
                    sb.AppendLine();
                }
                else if (block is DocxImage img)
                {
                    var key = $"fig_{++figIdx}";
                    imageStore?[key] = img.Bytes;
                    sb.AppendLine($"![{img.AltText}](makaw-img://{key})");
                    sb.AppendLine();
                }
                else if (block is DocxTable tbl && tbl.Rows.Count > 0)
                {
                    var cols = tbl.Rows[0].Cells.Count;
                    for (var r = 0; r < tbl.Rows.Count; r++)
                    {
                        var cells = tbl.Rows[r].Cells.Select(c => c.Replace('\n', ' ').Replace("|", "\\|"));
                        sb.AppendLine($"| {string.Join(" | ", cells)} |");
                        if (r == 0)
                        {
                            sb.AppendLine($"| {string.Join(" | ", Enumerable.Repeat("---", cols))} |");
                        }
                    }
                    sb.AppendLine();
                }
            }
        }
        var body = sb.ToString().TrimEnd();
        if (doc.Footnotes is { Count: > 0 })
        {
            var fnSb = new StringBuilder(body);
            if (fnSb.Length > 0) fnSb.Append("\n\n");
            foreach (var fn in doc.Footnotes)
                fnSb.AppendLine(fn.IsEndnote ? $"[^e{fn.Id}]: {fn.Text}" : $"[^{fn.Id}]: {fn.Text}");
            body = fnSb.ToString().TrimEnd();
        }
        if (doc.Comments is { Count: > 0 })
        {
            var cmSb = new StringBuilder(body);
            if (cmSb.Length > 0) cmSb.Append("\n\n");
            foreach (var cm in doc.Comments)
                cmSb.AppendLine($"[^c{cm.Id}]: {cm.Author}|{cm.Text}");
            body = cmSb.ToString().TrimEnd();
        }
        if (!string.IsNullOrWhiteSpace(doc.CitationsJson))
            body = CitationFormatterService.InjectBibComment(CitationDocumentState.FromJson(doc.CitationsJson), body);
        return doc.Layout is not null ? FolioRichCodec.InjectLayoutHeader(doc.Layout, body) : body;
    }

    internal static bool TryParseMarkdownImage(string line, out string alt, out string src)
    {
        alt = "";
        src = "";
        var m = Regex.Match(line.Trim(), @"^!\[([^\]]*)\]\(([^)]+)\)$");
        if (!m.Success) return false;
        alt = m.Groups[1].Value.Trim();
        src = m.Groups[2].Value.Trim();
        return src.Length > 0;
    }

    internal static void SaveDocx(string path, string markup) => SaveDocx(path, markup, null, null, null);

    internal static void SaveDocx(string path, string markup, DocxExportOptions? options) =>
        SaveDocx(path, markup, options, null, null);

    internal static void SaveDocx(
        string path,
        string markup,
        DocxExportOptions? options,
        IDictionary<string, byte[]>? embeddedImages,
        DocPageLayout? explicitLayout = null)
    {
        var (parsedLayout, cleanBody) = FolioRichCodec.ExtractLayoutAndBody(markup ?? "");
        var apaFlag = options?.Apa7th == true;
        var layout = explicitLayout
            ?? parsedLayout
            ?? (apaFlag ? DocPageLayout.ForPreset(DocScholarlyPreset.Apa7th) : new DocPageLayout());

        if (apaFlag && string.IsNullOrWhiteSpace(layout.HeaderText) && !string.IsNullOrWhiteSpace(options?.RunningHead))
        {
            layout = layout with { HeaderText = options!.RunningHead.Trim(), ShowPageNumbers = true };
        }
        else if (apaFlag && !string.IsNullOrWhiteSpace(options?.RunningHead) && layout.HeaderText == "RUNNING HEAD")
        {
            layout = layout with { HeaderText = options!.RunningHead.Trim() };
        }

        var useAcademic = layout.Preset != DocScholarlyPreset.Standard || apaFlag;
        var (bibState, withoutBib) = CitationFormatterService.ExtractBibAndBody(cleanBody);
        var (notesBody, allNotes) = CitationFormatterService.ExtractFootnotes(withoutBib);
        var footnotes = allNotes.Where(f => !f.IsEndnote).ToArray();
        var endnotes = allNotes.Where(f => f.IsEndnote).ToArray();
        var (bodyClean, comments) = CitationFormatterService.ExtractComments(notesBody);
        var imageParts = new List<EmbeddedImagePart>();
        var linkParts = new List<(string RelId, string Url)>();
        var bodyElements = BuildWordBodyElements(bodyClean, layout, useAcademic, embeddedImages, imageParts, linkParts);

        var (pwIn, phIn) = layout.DimensionsInches();
        var pgW = (int)Math.Round(pwIn * 1440.0);
        var pgH = (int)Math.Round(phIn * 1440.0);
        var pgSz = new XElement(W + "pgSz", new XAttribute(W + "w", pgW), new XAttribute(W + "h", pgH));
        if (layout.Orientation == DocOrientation.Landscape)
            pgSz.Add(new XAttribute(W + "orient", "landscape"));

        var hasHeader = !string.IsNullOrWhiteSpace(layout.HeaderText) || layout.ShowPageNumbers;
        var hasFooter = !string.IsNullOrWhiteSpace(layout.FooterText);

        var sectPr = new XElement(W + "sectPr");
        if (hasHeader)
            sectPr.Add(new XElement(W + "headerReference", new XAttribute(W + "type", "default"), new XAttribute(R + "id", "rIdHeader1")));
        if (hasFooter)
            sectPr.Add(new XElement(W + "footerReference", new XAttribute(W + "type", "default"), new XAttribute(R + "id", "rIdFooter1")));
        if (layout.DifferentFirstPage)
            sectPr.Add(new XElement(W + "titlePg"));
        sectPr.Add(pgSz);
        sectPr.Add(new XElement(W + "pgMar",
            new XAttribute(W + "top", Twips(layout.MarginTopIn)),
            new XAttribute(W + "right", Twips(layout.MarginRightIn)),
            new XAttribute(W + "bottom", Twips(layout.MarginBottomIn)),
            new XAttribute(W + "left", Twips(layout.MarginLeftIn)),
            new XAttribute(W + "header", "720"),
            new XAttribute(W + "footer", "720")));
        if (layout.Columns == 2)
            sectPr.Add(new XElement(W + "cols", new XAttribute(W + "num", "2"), new XAttribute(W + "space", "432")));

        bodyElements.Add(sectPr);

        var wpNs = Wp;
        var aNs = A;
        var picNs = Pic;
        var documentXml = new XDocument(
            new XDeclaration("1.0", "UTF-8", "yes"),
            new XElement(W + "document",
                new XAttribute(XNamespace.Xmlns + "w", W),
                new XAttribute(XNamespace.Xmlns + "m", M),
                new XAttribute(XNamespace.Xmlns + "r", R),
                new XAttribute(XNamespace.Xmlns + "wp", wpNs),
                new XAttribute(XNamespace.Xmlns + "a", aNs),
                new XAttribute(XNamespace.Xmlns + "pic", picNs),
                new XElement(W + "body", bodyElements)));

        var mediaExtDefaults = imageParts
            .Select(p => (Ext: p.Extension, Ct: p.ContentType))
            .Distinct()
            .Select(x => $"  <Default Extension=\"{x.Ext}\" ContentType=\"{x.Ct}\"/>")
            .ToArray();
        var mediaDefaultsXml = mediaExtDefaults.Length > 0 ? "\n" + string.Join("\n", mediaExtDefaults) : "";
        var jsonDefault = bibState.Entries.Count > 0 ? "\n  <Default Extension=\"json\" ContentType=\"application/json\"/>" : "";
        var headerOverride = hasHeader
            ? "\n  <Override PartName=\"/word/header1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.header+xml\"/>"
            : "";
        var footerOverride = hasFooter
            ? "\n  <Override PartName=\"/word/footer1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.footer+xml\"/>"
            : "";
        var footnotesOverride = footnotes.Length > 0
            ? "\n  <Override PartName=\"/word/footnotes.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.footnotes+xml\"/>"
            : "";
        var endnotesOverride = endnotes.Length > 0
            ? "\n  <Override PartName=\"/word/endnotes.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.endnotes+xml\"/>"
            : "";
        var commentsOverride = comments.Count > 0
            ? "\n  <Override PartName=\"/word/comments.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.comments+xml\"/>"
            : "";

        var contentTypes = $@"<?xml version=""1.0"" encoding=""UTF-8"" standalone=""yes""?>
<Types xmlns=""http://schemas.openxmlformats.org/package/2006/content-types"">
  <Default Extension=""rels"" ContentType=""application/vnd.openxmlformats-package.relationships+xml""/>
  <Default Extension=""xml"" ContentType=""application/xml""/>{jsonDefault}{mediaDefaultsXml}
  <Override PartName=""/word/document.xml"" ContentType=""application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml""/>
  <Override PartName=""/word/styles.xml"" ContentType=""application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml""/>
  <Override PartName=""/word/numbering.xml"" ContentType=""application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml""/>{headerOverride}{footerOverride}{footnotesOverride}{endnotesOverride}{commentsOverride}
</Types>";

        const string rootRels = @"<?xml version=""1.0"" encoding=""UTF-8"" standalone=""yes""?>
<Relationships xmlns=""http://schemas.openxmlformats.org/package/2006/relationships"">
  <Relationship Id=""rId1"" Type=""http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument"" Target=""word/document.xml""/>
</Relationships>";

        var relEntries = new StringBuilder();
        relEntries.AppendLine("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>");
        relEntries.AppendLine("<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">");
        relEntries.AppendLine("  <Relationship Id=\"rIdStyles\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/>");
        relEntries.AppendLine("  <Relationship Id=\"rIdNumbering\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering\" Target=\"numbering.xml\"/>");
        if (hasHeader)
            relEntries.AppendLine("  <Relationship Id=\"rIdHeader1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/header\" Target=\"header1.xml\"/>");
        if (hasFooter)
            relEntries.AppendLine("  <Relationship Id=\"rIdFooter1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/footer\" Target=\"footer1.xml\"/>");
        if (footnotes.Length > 0)
            relEntries.AppendLine("  <Relationship Id=\"rIdFootnotes\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/footnotes\" Target=\"footnotes.xml\"/>");
        if (endnotes.Length > 0)
            relEntries.AppendLine("  <Relationship Id=\"rIdEndnotes\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/endnotes\" Target=\"endnotes.xml\"/>");
        if (comments.Count > 0)
            relEntries.AppendLine("  <Relationship Id=\"rIdComments\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/comments\" Target=\"comments.xml\"/>");
        foreach (var img in imageParts)
            relEntries.AppendLine($"  <Relationship Id=\"{img.RelId}\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"media/{Path.GetFileName(img.ZipPath)}\"/>");
        foreach (var link in linkParts)
            relEntries.AppendLine($"  <Relationship Id=\"{link.RelId}\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink\" Target=\"{WebUtility.HtmlEncode(link.Url)}\" TargetMode=\"External\"/>");
        relEntries.AppendLine("</Relationships>");

        var stylesXml = BuildStylesXml(layout, useAcademic);
        var numberingXml = BuildNumberingXml();

        var fontEsc = WebUtility.HtmlEncode(layout.DefaultFontFamily);
        var szHalfPts = (int)Math.Round(layout.DefaultFontSizePt * 2);
        var hdrLabel = WebUtility.HtmlEncode(layout.HeaderText.Length > 60 ? layout.HeaderText[..60] : layout.HeaderText);
        string headerXml;
        if (layout.Preset == DocScholarlyPreset.Mla9)
        {
            var mlaPrefix = string.IsNullOrEmpty(hdrLabel) ? "" : $@"<w:r><w:rPr><w:rFonts w:ascii=""{fontEsc}"" w:hAnsi=""{fontEsc}""/><w:sz w:val=""{szHalfPts}""/></w:rPr><w:t xml:space=""preserve"">{hdrLabel} </w:t></w:r>";
            var mlaPage = layout.ShowPageNumbers ? @"<w:fldSimple w:instr=""PAGE""/>" : "";
            headerXml = $@"<?xml version=""1.0"" encoding=""UTF-8"" standalone=""yes""?>
<w:hdr xmlns:w=""http://schemas.openxmlformats.org/wordprocessingml/2006/main"">
  <w:p>
    <w:pPr><w:jc w:val=""right""/></w:pPr>
    {mlaPrefix}
    {mlaPage}
  </w:p>
</w:hdr>";
        }
        else if (string.IsNullOrWhiteSpace(hdrLabel) && layout.ShowPageNumbers)
        {
            headerXml = $@"<?xml version=""1.0"" encoding=""UTF-8"" standalone=""yes""?>
<w:hdr xmlns:w=""http://schemas.openxmlformats.org/wordprocessingml/2006/main"">
  <w:p>
    <w:pPr><w:jc w:val=""right""/></w:pPr>
    <w:fldSimple w:instr=""PAGE""/>
  </w:p>
</w:hdr>";
        }
        else
        {
            var pageFieldRun = layout.ShowPageNumbers ? "<w:r><w:tab/></w:r><w:fldSimple w:instr=\"PAGE\"/>" : "";
            headerXml = $@"<?xml version=""1.0"" encoding=""UTF-8"" standalone=""yes""?>
<w:hdr xmlns:w=""http://schemas.openxmlformats.org/wordprocessingml/2006/main"">
  <w:p>
    <w:pPr><w:tabs><w:tab w:val=""right"" w:pos=""{(int)Math.Round(layout.PrintableWidthInches() * 1440)}""/></w:tabs></w:pPr>
    <w:r><w:rPr><w:rFonts w:ascii=""{fontEsc}"" w:hAnsi=""{fontEsc}""/><w:sz w:val=""{szHalfPts}""/></w:rPr><w:t>{hdrLabel}</w:t></w:r>
    {pageFieldRun}
  </w:p>
</w:hdr>";
        }

        var footerXml = $@"<?xml version=""1.0"" encoding=""UTF-8"" standalone=""yes""?>
<w:ftr xmlns:w=""http://schemas.openxmlformats.org/wordprocessingml/2006/main"">
  <w:p>
    <w:pPr><w:jc w:val=""center""/></w:pPr>
    <w:r><w:rPr><w:rFonts w:ascii=""{fontEsc}"" w:hAnsi=""{fontEsc}""/><w:sz w:val=""20""/></w:rPr><w:t>{WebUtility.HtmlEncode(layout.FooterText)}</w:t></w:r>
  </w:p>
</w:ftr>";

        var tmpPath = $"{path}.{Guid.NewGuid():N}.tmp";
        try
        {
            using (var fs = new FileStream(tmpPath, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            using (var zip = new ZipArchive(fs, ZipArchiveMode.Create, leaveOpen: false))
            {
                WriteZipText(zip, "[Content_Types].xml", contentTypes);
                WriteZipText(zip, "_rels/.rels", rootRels);
                WriteZipText(zip, "word/_rels/document.xml.rels", relEntries.ToString());
                WriteZipText(zip, "word/styles.xml", stylesXml);
                WriteZipText(zip, "word/numbering.xml", numberingXml);
                if (hasHeader) WriteZipText(zip, "word/header1.xml", headerXml);
                if (hasFooter) WriteZipText(zip, "word/footer1.xml", footerXml);
                if (footnotes.Length > 0) WriteZipText(zip, "word/footnotes.xml", BuildFootnotesXml(footnotes, fontEsc, szHalfPts));
                if (endnotes.Length > 0) WriteZipText(zip, "word/endnotes.xml", BuildEndnotesXml(endnotes, fontEsc, szHalfPts));
                if (comments.Count > 0) WriteZipText(zip, "word/comments.xml", BuildCommentsXml(comments, fontEsc, szHalfPts));
                if (bibState.Entries.Count > 0) WriteZipText(zip, "customXml/makaw-bib.json", bibState.ToJson());

                foreach (var img in imageParts)
                {
                    var me = zip.CreateEntry(img.ZipPath, CompressionLevel.NoCompression);
                    using var ms = me.Open();
                    ms.Write(img.Bytes, 0, img.Bytes.Length);
                }

                var docEntry = zip.CreateEntry("word/document.xml");
                using var docStream = docEntry.Open();
                documentXml.Save(docStream);
            }
            File.Move(tmpPath, path, overwrite: true);
        }
        catch
        {
            try { if (File.Exists(tmpPath)) File.Delete(tmpPath); } catch { }
            throw;
        }
    }

    private static string BuildStylesXml(DocPageLayout layout, bool academic)
    {
        var fontEsc = WebUtility.HtmlEncode(layout.DefaultFontFamily);
        var lineVal = Math.Clamp((int)Math.Round(layout.LineSpacing * 240.0), 200, 720);
        var beforeTwips = (int)Math.Round(layout.SpaceBeforePt * 20.0);
        var afterTwips = (int)Math.Round(layout.SpaceAfterPt * 20.0);
        var sz = Math.Clamp((int)Math.Round(layout.DefaultFontSizePt * 2.0), 16, 72);
        var firstIndentTwips = Math.Clamp((int)Math.Round(layout.FirstLineIndentIn * 1440.0), 0, 2880);
        var h1Jc = academic ? "<w:jc w:val=\"center\"/>" : "";
        var h1Bold = layout.Preset == DocScholarlyPreset.Mla9 ? "" : "<w:b/>";
        var h1Sz = academic ? sz : Math.Max(sz + 14, 40);
        var h2Sz = academic ? sz : Math.Max(sz + 8, 32);
        var h3Sz = academic ? sz : Math.Max(sz + 4, 26);

        return $@"<?xml version=""1.0"" encoding=""UTF-8"" standalone=""yes""?>
<w:styles xmlns:w=""http://schemas.openxmlformats.org/wordprocessingml/2006/main"">
  <w:style w:type=""paragraph"" w:default=""1"" w:styleId=""Normal"">
    <w:name w:val=""Normal""/>
    <w:pPr><w:spacing w:before=""{beforeTwips}"" w:after=""{afterTwips}"" w:line=""{lineVal}"" w:lineRule=""auto""/></w:pPr>
    <w:rPr><w:rFonts w:ascii=""{fontEsc}"" w:hAnsi=""{fontEsc}""/><w:sz w:val=""{sz}""/><w:szCs w:val=""{sz}""/></w:rPr>
  </w:style>
  <w:style w:type=""paragraph"" w:styleId=""BodyIndent"">
    <w:name w:val=""Body Indent""/>
    <w:basedOn w:val=""Normal""/>
    <w:pPr><w:spacing w:before=""0"" w:after=""{afterTwips}"" w:line=""{lineVal}"" w:lineRule=""auto""/><w:ind w:firstLine=""{firstIndentTwips}""/></w:pPr>
    <w:rPr><w:rFonts w:ascii=""{fontEsc}"" w:hAnsi=""{fontEsc}""/><w:sz w:val=""{sz}""/></w:rPr>
  </w:style>
  <w:style w:type=""paragraph"" w:styleId=""ApaReference"">
    <w:name w:val=""Academic Reference""/>
    <w:basedOn w:val=""Normal""/>
    <w:pPr><w:spacing w:before=""0"" w:after=""{afterTwips}"" w:line=""{lineVal}"" w:lineRule=""auto""/><w:ind w:left=""720"" w:hanging=""720""/></w:pPr>
    <w:rPr><w:rFonts w:ascii=""{fontEsc}"" w:hAnsi=""{fontEsc}""/><w:sz w:val=""{sz}""/></w:rPr>
  </w:style>
  <w:style w:type=""paragraph"" w:styleId=""Heading1"">
    <w:name w:val=""heading 1""/>
    <w:basedOn w:val=""Normal""/>
    <w:pPr>{h1Jc}<w:spacing w:before=""120"" w:after=""80"" w:line=""{lineVal}"" w:lineRule=""auto""/><w:outlineLvl w:val=""0""/></w:pPr>
    <w:rPr><w:rFonts w:ascii=""{fontEsc}"" w:hAnsi=""{fontEsc}""{h1Bold}/><w:sz w:val=""{h1Sz}""/></w:rPr>
  </w:style>
  <w:style w:type=""paragraph"" w:styleId=""MlaCenterHeading"">
    <w:name w:val=""MLA Centered Heading""/>
    <w:basedOn w:val=""Normal""/>
    <w:pPr><w:jc w:val=""center""/><w:spacing w:before=""100"" w:after=""60"" w:line=""{lineVal}"" w:lineRule=""auto""/><w:outlineLvl w:val=""1""/></w:pPr>
    <w:rPr><w:rFonts w:ascii=""{fontEsc}"" w:hAnsi=""{fontEsc}""/><w:sz w:val=""{h2Sz}""/></w:rPr>
  </w:style>
  <w:style w:type=""paragraph"" w:styleId=""Heading2"">
    <w:name w:val=""heading 2""/>
    <w:basedOn w:val=""Normal""/>
    <w:pPr><w:jc w:val=""left""/><w:spacing w:before=""100"" w:after=""60"" w:line=""{lineVal}"" w:lineRule=""auto""/><w:outlineLvl w:val=""1""/></w:pPr>
    <w:rPr><w:rFonts w:ascii=""{fontEsc}"" w:hAnsi=""{fontEsc}""/><w:b/><w:sz w:val=""{h2Sz}""/></w:rPr>
  </w:style>
  <w:style w:type=""paragraph"" w:styleId=""Heading3"">
    <w:name w:val=""heading 3""/>
    <w:basedOn w:val=""Normal""/>
    <w:pPr><w:jc w:val=""left""/><w:spacing w:before=""80"" w:after=""40"" w:line=""{lineVal}"" w:lineRule=""auto""/><w:outlineLvl w:val=""2""/></w:pPr>
    <w:rPr><w:rFonts w:ascii=""{fontEsc}"" w:hAnsi=""{fontEsc}""/><w:b/><w:i/><w:sz w:val=""{h3Sz}""/></w:rPr>
  </w:style>
  <w:style w:type=""paragraph"" w:styleId=""QuoteBlock"">
    <w:name w:val=""Quote""/>
    <w:basedOn w:val=""Normal""/>
    <w:pPr><w:ind w:left=""720""/><w:pBdr><w:left w:val=""single"" w:sz=""18"" w:space=""8"" w:color=""2563EB""/></w:pBdr></w:pPr>
    <w:rPr><w:i/><w:color w:val=""334155""/></w:rPr>
  </w:style>
</w:styles>";
    }

    private static string BuildNumberingXml() => @"<?xml version=""1.0"" encoding=""UTF-8"" standalone=""yes""?>
<w:numbering xmlns:w=""http://schemas.openxmlformats.org/wordprocessingml/2006/main"">
  <w:abstractNum w:abstractNumId=""1"">
    <w:lvl w:ilvl=""0""><w:start w:val=""1""/><w:numFmt w:val=""decimal""/><w:lvlText w:val=""%1.""/><w:lvlJc w:val=""left""/><w:pPr><w:ind w:left=""720"" w:hanging=""360""/></w:pPr></w:lvl>
  </w:abstractNum>
  <w:abstractNum w:abstractNumId=""2"">
    <w:lvl w:ilvl=""0""><w:start w:val=""1""/><w:numFmt w:val=""bullet""/><w:lvlText w:val=""•""/><w:lvlJc w:val=""left""/><w:pPr><w:ind w:left=""720"" w:hanging=""360""/></w:pPr></w:lvl>
  </w:abstractNum>
  <w:num w:numId=""1""><w:abstractNumId w:val=""1""/></w:num>
  <w:num w:numId=""2""><w:abstractNumId w:val=""2""/></w:num>
</w:numbering>";

    internal static IReadOnlyList<PdfExportBlock> BuildPdfBlocks(string markup)
    {
        var (_, body) = FolioRichCodec.ExtractLayoutAndBody(markup ?? "");
        var blocks = new List<PdfExportBlock>();
        var lines = body.Split('\n');
        var i = 0;
        while (i < lines.Length)
        {
            var line = lines[i].Trim();
            if (line.Length == 0 || line.StartsWith("<!--", StringComparison.Ordinal)) { i++; continue; }

            if (TryParseMarkdownImage(line, out var imgAlt, out _))
            {
                var (cap, _, _) = FolioRichCodec.ParseImageMeta(imgAlt);
                blocks.Add(new PdfExportBlock(PdfExportBlockKind.Callout, $"[Figure: {cap}]"));
                i++;
                continue;
            }

            if (line.StartsWith("$$", StringComparison.Ordinal))
            {
                var eq = new StringBuilder();
                if (line.Length > 4 && line.EndsWith("$$", StringComparison.Ordinal))
                {
                    eq.Append(line[2..^2].Trim());
                    i++;
                }
                else
                {
                    eq.Append(line[2..]).Append(' ');
                    i++;
                    while (i < lines.Length)
                    {
                        var cur = lines[i].Trim();
                        i++;
                        if (cur.EndsWith("$$", StringComparison.Ordinal))
                        {
                            eq.Append(cur[..^2]);
                            break;
                        }
                        eq.Append(cur).Append(' ');
                    }
                }
                blocks.Add(new PdfExportBlock(PdfExportBlockKind.Equation, LatexMathRenderer.RenderMathToUnicode(eq.ToString())));
                continue;
            }

            if (line is "---" or "***" or "___")
            {
                blocks.Add(new PdfExportBlock(PdfExportBlockKind.Paragraph, "────────────────────────────────────────"));
            }
            else if (line.StartsWith("> ", StringComparison.Ordinal))
            {
                blocks.Add(new PdfExportBlock(PdfExportBlockKind.Callout, CleanMarkdownText(line[2..])));
            }
            else if (line.StartsWith("- [x] ", StringComparison.OrdinalIgnoreCase) || line.StartsWith("- [X] ", StringComparison.Ordinal))
            {
                blocks.Add(new PdfExportBlock(PdfExportBlockKind.ListItem, "☑ " + CleanMarkdownText(line[6..])));
            }
            else if (line.StartsWith("- [ ] ", StringComparison.Ordinal))
            {
                blocks.Add(new PdfExportBlock(PdfExportBlockKind.ListItem, "☐ " + CleanMarkdownText(line[6..])));
            }
            else if (line.StartsWith("### ", StringComparison.Ordinal) || line.StartsWith("#### ", StringComparison.Ordinal))
                blocks.Add(new PdfExportBlock(PdfExportBlockKind.Heading3, CleanMarkdownText(line.TrimStart('#').Trim())));
            else if (line.StartsWith("## ", StringComparison.Ordinal))
                blocks.Add(new PdfExportBlock(PdfExportBlockKind.Heading2, CleanMarkdownText(line[3..])));
            else if (line.StartsWith("# ", StringComparison.Ordinal))
                blocks.Add(new PdfExportBlock(PdfExportBlockKind.Heading1, CleanMarkdownText(line[2..])));
            else if (line.StartsWith("- ", StringComparison.Ordinal) || line.StartsWith("* ", StringComparison.Ordinal))
                blocks.Add(new PdfExportBlock(PdfExportBlockKind.ListItem, CleanMarkdownText(line[2..])));
            else if (Regex.IsMatch(line, @"^\d+\.\s+"))
            {
                blocks.Add(new PdfExportBlock(PdfExportBlockKind.ListItem, CleanMarkdownText(line)));
            }
            else if (line.StartsWith("```", StringComparison.Ordinal))
            {
                var lang = line[3..].Trim();
                var codeSb = new StringBuilder();
                if (lang.Length > 0) codeSb.AppendLine($"[{lang}]");
                i++;
                while (i < lines.Length && !lines[i].Trim().StartsWith("```", StringComparison.Ordinal))
                {
                    codeSb.AppendLine(lines[i]);
                    i++;
                }
                blocks.Add(new PdfExportBlock(PdfExportBlockKind.Equation, codeSb.ToString().TrimEnd()));
                i++;
                continue;
            }
            else if (line.StartsWith('|') && line.EndsWith('|'))
            {
                if (!IsMarkdownTableSeparator(line))
                {
                    var cells = line.Trim('|').Split('|').Select(c => CleanMarkdownText(c.Trim()));
                    blocks.Add(new PdfExportBlock(PdfExportBlockKind.TableRow, string.Join("   |   ", cells)));
                }
            }
            else
            {
                blocks.Add(new PdfExportBlock(PdfExportBlockKind.Paragraph, CleanMarkdownText(line)));
            }
            i++;
        }
        return blocks;
    }

    internal static void ExportHtml(string path, string title, string markup) => ExportHtml(path, title, markup, null, null, null);

    internal static void ExportHtml(string path, string title, string markup, DocxExportOptions? options) =>
        ExportHtml(path, title, markup, options, null, null);

    internal static void ExportHtml(
        string path,
        string title,
        string markup,
        DocxExportOptions? options,
        IDictionary<string, byte[]>? embeddedImages,
        DocPageLayout? explicitLayout = null)
    {
        var (parsedLayout, body) = FolioRichCodec.ExtractLayoutAndBody(markup ?? "");
        var layout = explicitLayout
            ?? parsedLayout
            ?? (options?.Apa7th == true ? DocPageLayout.ForPreset(DocScholarlyPreset.Apa7th) : new DocPageLayout());

        var sb = new StringBuilder();
        sb.AppendLine("<!DOCTYPE html><html><head><meta charset=\"utf-8\">");
        sb.AppendLine($"<title>{WebUtility.HtmlEncode(title)}</title>");
        var pageRule = layout.ToCssPageRule();
        var colRule = layout.Columns == 2 ? "column-count:2;column-gap:0.28in;" : "";
        var academic = layout.Preset != DocScholarlyPreset.Standard || options?.Apa7th == true;
        var h1Css = academic ? $"text-align:center;font-size:{layout.DefaultFontSizePt}pt;font-weight:700" : "color:#0f172a";
        var pIndent = layout.FirstLineIndentIn > 0 ? $"text-indent:{layout.FirstLineIndentIn.ToString("0.##", CultureInfo.InvariantCulture)}in;" : "";

        sb.AppendLine("<style>");
        sb.AppendLine(pageRule);
        sb.AppendLine($"body{{font-family:'{WebUtility.HtmlEncode(layout.DefaultFontFamily)}',serif;font-size:{layout.DefaultFontSizePt.ToString("0.##", CultureInfo.InvariantCulture)}pt;max-width:{layout.PrintableWidthInches().ToString("0.##", CultureInfo.InvariantCulture)}in;margin:{layout.MarginTopIn.ToString("0.##", CultureInfo.InvariantCulture)}in auto;line-height:{layout.LineSpacing.ToString("0.##", CultureInfo.InvariantCulture)};color:#111;padding:0;{colRule}}}");
        sb.AppendLine($"h1{{{h1Css}}} h2{{font-size:1.15em;font-weight:700}} h3{{font-size:1.0em;font-weight:700;font-style:italic}}");
        sb.AppendLine($"p{{margin:{layout.SpaceBeforePt}pt 0 {layout.SpaceAfterPt}pt;{pIndent}}} .apa-ref{{padding-left:0.5in;text-indent:-0.5in}}");
        sb.AppendLine(".eq{background:#f8fafc;border-left:3px solid #2563eb;padding:10px 14px;text-align:center;font-family:'Cambria Math',serif;margin:12px 0}");
        sb.AppendLine("pre.code{background:#f4f6f9;border:1px solid #cbd5e1;border-left:3px solid #2563eb;padding:10px 12px;border-radius:4px;font-family:'Cascadia Code',Consolas,monospace;font-size:9.5pt;white-space:pre-wrap;text-indent:0}");
        sb.AppendLine("figure{margin:12px 0;text-align:center;text-indent:0} figure img{max-width:100%;height:auto} figcaption{font-size:9.5pt;color:#475569;font-style:italic}");
        sb.AppendLine("table{border-collapse:collapse;width:100%;margin:12px 0;text-indent:0} th,td{border:1px solid #94a3b8;padding:6px 10px;text-align:left} th{background:#e8eef5}");
        sb.AppendLine("</style></head><body>");

        var (_, bodyNoBib) = CitationFormatterService.ExtractBibAndBody(body);
        var (notesBody, allHtmlNotes) = CitationFormatterService.ExtractFootnotes(bodyNoBib);
        var (bodyClean, htmlComments) = CitationFormatterService.ExtractComments(notesBody);
        var footnotes = allHtmlNotes.Where(f => !f.IsEndnote).ToArray();
        var endnotes = allHtmlNotes.Where(f => f.IsEndnote).ToArray();
        var lines = bodyClean.Split('\n');
        var i = 0;
        var inRefs = false;
        while (i < lines.Length)
        {
            var trimmed = lines[i].Trim();
            if (trimmed.Length == 0 || trimmed.StartsWith("<!--", StringComparison.Ordinal)) { i++; continue; }

            if (TryParseMarkdownImage(trimmed, out var rawAlt, out var src))
            {
                var (cap, widthPct, align) = FolioRichCodec.ParseImageMeta(rawAlt);
                var dataUri = src;
                if (src.StartsWith("makaw-img://", StringComparison.OrdinalIgnoreCase) && embeddedImages is not null &&
                    embeddedImages.TryGetValue(src["makaw-img://".Length..], out var bytes) &&
                    FolioRichCodec.TryReadImageDimensions(bytes, out _, out _, out _, out var mime))
                {
                    dataUri = $"data:{mime};base64,{Convert.ToBase64String(bytes)}";
                }
                sb.AppendLine($"<figure style=\"text-align:{align}\"><img src=\"{dataUri}\" style=\"width:{widthPct}%\" alt=\"{WebUtility.HtmlEncode(cap)}\"/><figcaption>{WebUtility.HtmlEncode(cap)}</figcaption></figure>");
                i++;
                continue;
            }

            if (trimmed.StartsWith("```", StringComparison.Ordinal))
            {
                var lang = trimmed[3..].Trim();
                var codeSb = new StringBuilder();
                i++;
                while (i < lines.Length && !lines[i].Trim().StartsWith("```", StringComparison.Ordinal))
                {
                    codeSb.AppendLine(lines[i]);
                    i++;
                }
                sb.AppendLine($"<pre class=\"code\" data-lang=\"{WebUtility.HtmlEncode(lang)}\">{WebUtility.HtmlEncode(codeSb.ToString().TrimEnd())}</pre>");
                i++;
                continue;
            }

            if (trimmed.StartsWith("$$", StringComparison.Ordinal))
            {
                var eq = new StringBuilder();
                if (trimmed.Length > 4 && trimmed.EndsWith("$$", StringComparison.Ordinal)) { eq.Append(trimmed[2..^2].Trim()); i++; }
                else
                {
                    eq.Append(trimmed[2..]).Append(' ');
                    i++;
                    while (i < lines.Length)
                    {
                        var cur = lines[i].Trim();
                        i++;
                        if (cur.EndsWith("$$", StringComparison.Ordinal)) { eq.Append(cur[..^2]); break; }
                        eq.Append(cur).Append(' ');
                    }
                }
                sb.AppendLine($"<div class=\"eq\">{OmmlMathConverter.LatexToMathMl(eq.ToString(), displayBlock: true)}</div>");
                continue;
            }

            if (trimmed.StartsWith('|') && trimmed.EndsWith('|'))
            {
                var tableRows = new List<string[]>();
                while (i < lines.Length && lines[i].Trim().StartsWith('|') && lines[i].Trim().EndsWith('|'))
                {
                    var rowLine = lines[i].Trim();
                    if (!IsMarkdownTableSeparator(rowLine))
                        tableRows.Add(rowLine.Trim('|').Split('|').Select(c => CleanMarkdownText(c.Trim())).ToArray());
                    i++;
                }
                if (tableRows.Count > 0)
                {
                    sb.AppendLine("<table><thead><tr>");
                    foreach (var cell in tableRows[0]) sb.Append($"<th>{WebUtility.HtmlEncode(cell)}</th>");
                    sb.AppendLine("</tr></thead><tbody>");
                    for (var r = 1; r < tableRows.Count; r++)
                    {
                        sb.Append("<tr>");
                        foreach (var cell in tableRows[r]) sb.Append($"<td>{WebUtility.HtmlEncode(cell)}</td>");
                        sb.AppendLine("</tr>");
                    }
                    sb.AppendLine("</tbody></table>");
                }
                continue;
            }

            if (trimmed.StartsWith("## ", StringComparison.Ordinal))
            {
                var h = trimmed[3..];
                inRefs = h.Trim().Equals("References", StringComparison.OrdinalIgnoreCase) ||
                         h.Trim().Equals("Works Cited", StringComparison.OrdinalIgnoreCase) ||
                         h.Trim().Equals("Bibliography", StringComparison.OrdinalIgnoreCase);
                sb.AppendLine($"<h2>{FormatHtmlInline(h)}</h2>");
            }
            else if (trimmed.StartsWith("# ", StringComparison.Ordinal))
                sb.AppendLine($"<h1>{FormatHtmlInline(trimmed[2..])}</h1>");
            else if (trimmed.StartsWith("### ", StringComparison.Ordinal))
                sb.AppendLine($"<h3>{FormatHtmlInline(trimmed[4..])}</h3>");
            else if (trimmed.StartsWith("> ", StringComparison.Ordinal))
                sb.AppendLine($"<blockquote style=\"border-left:3px solid #3b82f6;padding:6px 12px;margin:8px 0\">{FormatHtmlInline(trimmed[2..])}</blockquote>");
            else if (trimmed.StartsWith("- ", StringComparison.Ordinal) || trimmed.StartsWith("* ", StringComparison.Ordinal))
                sb.AppendLine($"<p>&bull; {FormatHtmlInline(trimmed[2..])}</p>");
            else
            {
                var cls = academic && inRefs ? " class=\"apa-ref\"" : "";
                sb.AppendLine($"<p{cls}>{FormatHtmlInline(trimmed)}</p>");
            }
            i++;
        }

        if (footnotes.Length > 0)
        {
            sb.AppendLine("<hr/><section class=\"footnotes\"><h3>Footnotes</h3><ol>");
            foreach (var fn in footnotes)
                sb.AppendLine($"<li id=\"fn-{fn.Id}\">{WebUtility.HtmlEncode(fn.Text)}</li>");
            sb.AppendLine("</ol></section>");
        }
        if (endnotes.Length > 0)
        {
            sb.AppendLine("<hr/><section class=\"endnotes\"><h3>Endnotes</h3><ol>");
            foreach (var en in endnotes)
                sb.AppendLine($"<li id=\"en-{en.Id}\">{WebUtility.HtmlEncode(en.Text)}</li>");
            sb.AppendLine("</ol></section>");
        }
        if (htmlComments.Count > 0)
        {
            sb.AppendLine("<hr/><section class=\"comments\"><h3>Comments</h3>");
            foreach (var cm in htmlComments)
                sb.AppendLine($"<p id=\"cm-{cm.Id}\"><strong>{WebUtility.HtmlEncode(cm.Author)}:</strong> {WebUtility.HtmlEncode(cm.Text)}</p>");
            sb.AppendLine("</section>");
        }
        sb.AppendLine("</body></html>");
        File.WriteAllText(path, sb.ToString(), new UTF8Encoding(false));
    }

    private static string FormatHtmlInline(string raw)
    {
        var sb = new StringBuilder();
        var parts = Regex.Split(raw, @"(\[[^\]]+\]\((?:https?://|mailto:)[^)]+\)|\$[^$\r\n]+\$|\[\^e\d+\]|\[\^c\d+\]|\[\^\d+\])");
        foreach (var part in parts)
        {
            if (string.IsNullOrEmpty(part)) continue;
            if (part.Length >= 3 && part.StartsWith('$') && part.EndsWith('$'))
            {
                sb.Append(OmmlMathConverter.LatexToMathMl(part[1..^1], displayBlock: false));
                continue;
            }
            var linkMatch = Regex.Match(part, @"^\[([^\]]+)\]\(((?:https?|mailto):[^)]+)\)$");
            if (linkMatch.Success)
            {
                sb.Append($"<a href=\"{WebUtility.HtmlEncode(linkMatch.Groups[2].Value.Trim())}\">{WebUtility.HtmlEncode(CleanMarkdownText(linkMatch.Groups[1].Value))}</a>");
                continue;
            }
            var fnMatch = Regex.Match(part, @"^\[\^(\d+)\]$");
            if (fnMatch.Success)
            {
                var id = fnMatch.Groups[1].Value;
                sb.Append($"<sup><a href=\"#fn-{id}\">[{id}]</a></sup>");
                continue;
            }
            var enMatch = Regex.Match(part, @"^\[\^e(\d+)\]$");
            if (enMatch.Success)
            {
                var id = enMatch.Groups[1].Value;
                sb.Append($"<sup><a href=\"#en-{id}\">[{id}]</a></sup>");
                continue;
            }
            var cmMatch = Regex.Match(part, @"^\[\^c(\d+)\]$");
            if (cmMatch.Success)
            {
                var id = cmMatch.Groups[1].Value;
                sb.Append($"<sup><a href=\"#cm-{id}\">[comment {id}]</a></sup>");
                continue;
            }
            sb.Append(WebUtility.HtmlEncode(CleanMarkdownText(part)));
        }
        return sb.ToString();
    }

    internal static void ExportLatex(string path, string title, string markup, DocPageLayout? layout = null)
    {
        var (parsed, body) = FolioRichCodec.ExtractLayoutAndBody(markup ?? "");
        var eff = layout ?? parsed ?? new DocPageLayout();
        var sb = new StringBuilder();
        var paperStr = eff.PaperSize == DocPaperSize.A4 ? "a4paper" : (eff.PaperSize == DocPaperSize.Legal ? "legalpaper" : "letterpaper");
        sb.AppendLine($"\\documentclass[{(int)Math.Round(eff.DefaultFontSizePt)}pt,{paperStr}]{{article}}");
        sb.AppendLine(string.Create(CultureInfo.InvariantCulture,
            $"\\usepackage[top={eff.MarginTopIn:0.##}in,bottom={eff.MarginBottomIn:0.##}in,left={eff.MarginLeftIn:0.##}in,right={eff.MarginRightIn:0.##}in]{{geometry}}"));
        sb.AppendLine("\\usepackage{amsmath,amssymb,graphicx,listings}");
        sb.AppendLine("\\usepackage[hidelinks]{hyperref}");
        sb.AppendLine("\\usepackage{setspace}");
        sb.AppendLine(string.Create(CultureInfo.InvariantCulture, $"\\setstretch{{{eff.LineSpacing:0.##}}}"));
        sb.AppendLine($"\\title{{{EscapeLatex(title)}}}");
        sb.AppendLine("\\begin{document}");
        sb.AppendLine("\\maketitle");

        var (notesBody, allLatexNotes) = CitationFormatterService.ExtractFootnotes(body);
        var (bodyClean, _) = CitationFormatterService.ExtractComments(notesBody);
        var fnDict = allLatexNotes.Where(f => !f.IsEndnote).ToDictionary(f => f.Id, f => f.Text);
        var enDict = allLatexNotes.Where(f => f.IsEndnote).ToDictionary(f => f.Id, f => f.Text);
        if (enDict.Count > 0)
        {
            // \endnote needs the endnotes package; fall back to footnote
            // semantics when it is unavailable so the .tex always compiles.
            sb.Replace("\\begin{document}", "\\newcommand{\\endnote}[1]{\\footnote{#1}}\n\\begin{document}");
        }
        var lines = bodyClean.Split('\n');
        var i = 0;
        while (i < lines.Length)
        {
            var trimmed = lines[i].Trim();
            if (trimmed.Length == 0 || trimmed.StartsWith("<!--", StringComparison.Ordinal))
            {
                if (trimmed.Contains("pagebreak", StringComparison.OrdinalIgnoreCase)) sb.AppendLine("\\newpage");
                i++;
                continue;
            }
            if (trimmed.StartsWith("```", StringComparison.Ordinal))
            {
                var lang = trimmed[3..].Trim();
                sb.AppendLine($"\\begin{{lstlisting}}[language={lang}]");
                i++;
                while (i < lines.Length && !lines[i].Trim().StartsWith("```", StringComparison.Ordinal)) { sb.AppendLine(lines[i]); i++; }
                sb.AppendLine("\\end{lstlisting}");
                i++;
                continue;
            }
            if (trimmed.StartsWith("$$", StringComparison.Ordinal))
            {
                sb.AppendLine(trimmed);
                i++;
                if (!(trimmed.Length > 4 && trimmed.EndsWith("$$", StringComparison.Ordinal)))
                {
                    while (i < lines.Length)
                    {
                        var cur = lines[i];
                        sb.AppendLine(cur.TrimEnd('\r'));
                        i++;
                        if (cur.Trim().EndsWith("$$", StringComparison.Ordinal)) break;
                    }
                }
                continue;
            }
            if (trimmed.StartsWith("# ", StringComparison.Ordinal)) sb.AppendLine($"\\section*{{{FormatLatexLine(trimmed[2..], fnDict, enDict)}}}");
            else if (trimmed.StartsWith("## ", StringComparison.Ordinal)) sb.AppendLine($"\\section{{{FormatLatexLine(trimmed[3..], fnDict, enDict)}}}");
            else if (trimmed.StartsWith("### ", StringComparison.Ordinal)) sb.AppendLine($"\\subsection{{{FormatLatexLine(trimmed[4..], fnDict, enDict)}}}");
            else sb.AppendLine(FormatLatexLine(trimmed, fnDict, enDict) + "\n");
            i++;
        }
        sb.AppendLine("\\end{document}");
        File.WriteAllText(path, sb.ToString(), new UTF8Encoding(false));
    }

    internal static void ExportPlainText(string path, string markup)
    {
        var blocks = BuildPdfBlocks(markup);
        var text = string.Join("\r\n\r\n", blocks.Select(b => b.Text));
        File.WriteAllText(path, text, new UTF8Encoding(false));
    }

    internal static IReadOnlyList<DocOutlineItem> ExtractOutline(string markup)
    {
        var items = new List<DocOutlineItem>();
        var text = (markup ?? "").Replace("\r\n", "\n").Replace('\r', '\n');
        var pos = 0;
        var explicitHeadings = 0;
        foreach (var rawLine in text.Split('\n'))
        {
            var trimmed = rawLine.Trim();
            if (trimmed.StartsWith("### ", StringComparison.Ordinal))
            {
                items.Add(new DocOutlineItem(3, CleanMarkdownText(trimmed[4..]), pos));
                explicitHeadings++;
            }
            else if (trimmed.StartsWith("## ", StringComparison.Ordinal))
            {
                items.Add(new DocOutlineItem(2, CleanMarkdownText(trimmed[3..]), pos));
                explicitHeadings++;
            }
            else if (trimmed.StartsWith("# ", StringComparison.Ordinal))
            {
                items.Add(new DocOutlineItem(1, CleanMarkdownText(trimmed[2..]), pos));
                explicitHeadings++;
            }
            else if (trimmed.StartsWith("$$", StringComparison.Ordinal))
            {
                items.Add(new DocOutlineItem(2, "∑ Equation Block", pos));
            }
            pos += rawLine.Length + 1;
        }

        if (explicitHeadings == 0)
        {
            pos = 0;
            foreach (var rawLine in text.Split('\n'))
            {
                var trimmed = rawLine.Trim();
                if (trimmed.Length is >= 5 and <= 72 && Regex.IsMatch(trimmed, @"^\d+\.\s+[A-Z]"))
                {
                    items.Add(new DocOutlineItem(2, trimmed, pos));
                }
                pos += rawLine.Length + 1;
            }
        }
        return items;
    }

    internal static void ExportMarkdown(string path, string markup) =>
        File.WriteAllText(path, markup ?? "", new UTF8Encoding(false));

    private static List<XElement> BuildWordBodyElements(
        string markup,
        DocPageLayout layout,
        bool academic,
        IDictionary<string, byte[]>? embeddedImages,
        List<EmbeddedImagePart> imageParts,
        List<(string RelId, string Url)>? linkParts = null)
    {
        var elements = new List<XElement>();
        var lines = markup.Replace("\r\n", "\n").Replace('\r', '\n').Split('\n');
        var i = 0;
        var inReferences = false;
        var seenSectionHeading = false;
        var pendingNoIndent = false;
        string? pendingAlign = null;
        var docPrId = 1;

        while (i < lines.Length)
        {
            var rawLine = lines[i];
            var line = rawLine.Trim();
            while (line.Length > 0)
            {
                var am = Regex.Match(line, @"^<!--\s*align:(left|center|right|justify)\s*-->\s*", RegexOptions.IgnoreCase);
                if (am.Success)
                {
                    pendingAlign = am.Groups[1].Value.ToLowerInvariant();
                    line = line[am.Length..].Trim();
                    continue;
                }
                var nim = Regex.Match(line, @"^<!--\s*no-?indent\s*-->\s*", RegexOptions.IgnoreCase);
                if (nim.Success)
                {
                    pendingNoIndent = true;
                    line = line[nim.Length..].Trim();
                    continue;
                }
                break;
            }
            if (line.Length == 0) { i++; continue; }

            var vspaceMatch = Regex.Match(line, @"^<!--\s*vspace:(\d+)\s*-->$", RegexOptions.IgnoreCase);
            if (vspaceMatch.Success && int.TryParse(vspaceMatch.Groups[1].Value, out var vCount))
            {
                for (var v = 0; v < Math.Clamp(vCount, 1, 10); v++)
                    elements.Add(new XElement(W + "p", new XElement(W + "r", new XElement(W + "t", ""))));
                i++;
                continue;
            }

            if (Regex.IsMatch(line, @"^<!--\s*pagebreak\s*-->$", RegexOptions.IgnoreCase))
            {
                inReferences = false;
                pendingNoIndent = false;
                elements.Add(new XElement(W + "p", new XElement(W + "r", new XElement(W + "br", new XAttribute(W + "type", "page")))));
                i++;
                continue;
            }

            if (line.StartsWith("<!--", StringComparison.Ordinal)) { i++; continue; }

            if (TryParseMarkdownImage(line, out var rawAlt, out var src))
            {
                var (caption, widthPct, imgAlign) = FolioRichCodec.ParseImageMeta(rawAlt);
                var imgBytes = ResolveSafeImageBytes(src, embeddedImages);
                if (imgBytes is not null && FolioRichCodec.TryReadImageDimensions(imgBytes, out var pxW, out var pxH, out var ext, out var mime))
                {
                    var idx = imageParts.Count + 1;
                    var relId = $"rIdImg{idx}";
                    var zipPath = $"word/media/image{idx}.{ext}";
                    imageParts.Add(new EmbeddedImagePart(relId, zipPath, ext, mime, imgBytes, pxW, pxH, caption, widthPct, imgAlign));

                    var maxWidthIn = layout.PrintableWidthInches() * (widthPct / 100.0);
                    var maxEmuW = (long)Math.Round(maxWidthIn * 914400.0);
                    var emuW = Math.Min((long)pxW * 9525L, maxEmuW);
                    var emuH = pxW > 0 ? Math.Max(95250L, emuW * pxH / pxW) : 914400L;
                    var jc = imgAlign is "left" or "right" ? imgAlign : "center";
                    var prId = docPrId++;

                    elements.Add(new XElement(W + "p",
                        new XElement(W + "pPr", new XElement(W + "jc", new XAttribute(W + "val", jc))),
                        new XElement(W + "r",
                            new XElement(W + "drawing",
                                new XElement(Wp + "inline",
                                    new XAttribute("distT", "0"), new XAttribute("distB", "0"), new XAttribute("distL", "0"), new XAttribute("distR", "0"),
                                    new XElement(Wp + "extent", new XAttribute("cx", emuW), new XAttribute("cy", emuH)),
                                    new XElement(Wp + "docPr", new XAttribute("id", prId), new XAttribute("name", $"Picture {prId}"), new XAttribute("descr", rawAlt)),
                                    new XElement(A + "graphic",
                                        new XAttribute(XNamespace.Xmlns + "a", A),
                                        new XElement(A + "graphicData",
                                            new XAttribute("uri", "http://schemas.openxmlformats.org/drawingml/2006/picture"),
                                            new XElement(Pic + "pic",
                                                new XAttribute(XNamespace.Xmlns + "pic", Pic),
                                                new XElement(Pic + "nvPicPr",
                                                    new XElement(Pic + "cNvPr", new XAttribute("id", prId), new XAttribute("name", $"image{idx}.{ext}")),
                                                    new XElement(Pic + "cNvPicPr")),
                                                new XElement(Pic + "blipFill",
                                                    new XElement(A + "blip", new XAttribute(R + "embed", relId)),
                                                    new XElement(A + "stretch", new XElement(A + "fillRect"))),
                                                new XElement(Pic + "spPr",
                                                    new XElement(A + "xfrm",
                                                        new XElement(A + "off", new XAttribute("x", "0"), new XAttribute("y", "0")),
                                                        new XElement(A + "ext", new XAttribute("cx", emuW), new XAttribute("cy", emuH))),
                                                    new XElement(A + "prstGeom", new XAttribute("prst", "rect"), new XElement(A + "avLst")))))))))));

                    if (!string.IsNullOrWhiteSpace(caption))
                    {
                        elements.Add(new XElement(W + "p",
                            new XElement(W + "pPr", new XElement(W + "jc", new XAttribute(W + "val", jc))),
                            new XElement(W + "r", new XElement(W + "rPr", new XElement(W + "i"), new XElement(W + "sz", new XAttribute(W + "val", "19"))),
                                new XElement(W + "t", caption))));
                    }
                }
                else
                {
                    elements.Add(BuildStyledParagraph($"[Image: {caption}]", null, alignOverride: imgAlign, linkParts: linkParts));
                }
                pendingAlign = null;
                i++;
                continue;
            }

            if (line.StartsWith("```", StringComparison.Ordinal))
            {
                var lang = line[3..].Trim();
                var codeLines = new List<string>();
                i++;
                while (i < lines.Length && !lines[i].Trim().StartsWith("```", StringComparison.Ordinal))
                {
                    codeLines.Add(lines[i].TrimEnd('\r'));
                    i++;
                }
                elements.Add(BuildCodeSnippetTable(lang, codeLines));
                pendingAlign = null;
                i++;
                continue;
            }

            if (line.StartsWith("$$", StringComparison.Ordinal))
            {
                var eq = new StringBuilder();
                if (line.Length > 4 && line.EndsWith("$$", StringComparison.Ordinal))
                {
                    eq.Append(line[2..^2].Trim());
                    i++;
                }
                else
                {
                    eq.Append(line[2..]).Append(' ');
                    i++;
                    while (i < lines.Length)
                    {
                        var cur = lines[i].Trim();
                        i++;
                        if (cur.EndsWith("$$", StringComparison.Ordinal)) { eq.Append(cur[..^2]); break; }
                        eq.Append(cur).Append(' ');
                    }
                }
                elements.Add(new XElement(W + "p",
                    new XElement(W + "pPr", new XElement(W + "jc", new XAttribute(W + "val", "center"))),
                    OmmlMathConverter.LatexToOmml(eq.ToString(), displayBlock: true)));
                pendingAlign = null;
                continue;
            }

            if (line.StartsWith('|') && line.EndsWith('|'))
            {
                var tableLines = new List<string>();
                while (i < lines.Length && lines[i].Trim().StartsWith('|') && lines[i].Trim().EndsWith('|'))
                {
                    var rowLine = lines[i].Trim();
                    if (!IsMarkdownTableSeparator(rowLine)) tableLines.Add(rowLine);
                    i++;
                }
                if (tableLines.Count > 0) elements.Add(BuildWordTable(tableLines, linkParts));
                pendingAlign = null;
                continue;
            }

            if (line is "---" or "***" or "___")
            {
                elements.Add(new XElement(W + "p",
                    new XElement(W + "pPr", new XElement(W + "pBdr", new XElement(W + "bottom", new XAttribute(W + "val", "single"), new XAttribute(W + "sz", "6"), new XAttribute(W + "color", "CBD5E1"))))));
                pendingAlign = null;
                i++;
                continue;
            }

            if (line.StartsWith("#### ", StringComparison.Ordinal) || line.StartsWith("### ", StringComparison.Ordinal))
            {
                seenSectionHeading = true;
                inReferences = false;
                pendingNoIndent = false;
                elements.Add(BuildStyledParagraph(line.TrimStart('#').Trim(), "Heading3", alignOverride: pendingAlign, linkParts: linkParts));
            }
            else if (line.StartsWith("## ", StringComparison.Ordinal))
            {
                var headingText = line[3..];
                seenSectionHeading = true;
                pendingNoIndent = false;
                var hLow = headingText.Trim();
                inReferences = hLow.Equals("References", StringComparison.OrdinalIgnoreCase) ||
                               hLow.Equals("Works Cited", StringComparison.OrdinalIgnoreCase) ||
                               hLow.Equals("Bibliography", StringComparison.OrdinalIgnoreCase);
                var isCenteredAcademicH2 = academic && (inReferences || hLow.Equals("Abstract", StringComparison.OrdinalIgnoreCase)) &&
                                           layout.Preset != DocScholarlyPreset.Ieee;
                var h2Style = layout.Preset == DocScholarlyPreset.Mla9 && isCenteredAcademicH2 ? "MlaCenterHeading" : "Heading2";
                elements.Add(BuildStyledParagraph(headingText, h2Style, alignOverride: pendingAlign ?? (isCenteredAcademicH2 ? "center" : null), linkParts: linkParts));
            }
            else if (line.StartsWith("# ", StringComparison.Ordinal))
            {
                inReferences = false;
                pendingNoIndent = false;
                elements.Add(BuildStyledParagraph(line[2..], "Heading1", alignOverride: pendingAlign, linkParts: linkParts));
            }
            else if (line.StartsWith("> ", StringComparison.Ordinal))
            {
                pendingNoIndent = false;
                elements.Add(BuildStyledParagraph(line[2..], "QuoteBlock", alignOverride: pendingAlign, linkParts: linkParts));
            }
            else if (line.StartsWith("- ", StringComparison.Ordinal) || line.StartsWith("* ", StringComparison.Ordinal))
            {
                pendingNoIndent = false;
                elements.Add(BuildListParagraph(line[2..], numId: "2", linkParts));
            }
            else if (Regex.IsMatch(line, @"^\d+\.\s+"))
            {
                pendingNoIndent = false;
                var itemBody = Regex.Replace(line, @"^\d+\.\s+", "");
                elements.Add(BuildListParagraph(itemBody, numId: "1", linkParts));
            }
            else
            {
                string? bodyStyle = null;
                if (academic)
                {
                    bodyStyle = inReferences && layout.Preset != DocScholarlyPreset.Ieee
                        ? "ApaReference"
                        : (pendingNoIndent || pendingAlign is "center" or "right"
                            ? "Normal"
                            : (seenSectionHeading ? "BodyIndent" : "Normal"));
                }
                pendingNoIndent = false;
                elements.Add(BuildStyledParagraph(line, bodyStyle, alignOverride: pendingAlign ?? (layout.DefaultAlignment != "left" ? layout.DefaultAlignment : null), linkParts: linkParts));
            }
            pendingAlign = null;
            i++;
        }

        if (elements.Count == 0)
        {
            elements.Add(new XElement(W + "p", new XElement(W + "r", new XElement(W + "t", ""))));
        }
        return elements;
    }

    private static byte[]? ResolveSafeImageBytes(string src, IDictionary<string, byte[]>? embeddedImages)
    {
        if (src.StartsWith("makaw-img://", StringComparison.OrdinalIgnoreCase))
        {
            var key = src["makaw-img://".Length..];
            return embeddedImages is not null && embeddedImages.TryGetValue(key, out var b) ? b : null;
        }
        if (src.StartsWith("data:image/", StringComparison.OrdinalIgnoreCase))
        {
            var comma = src.IndexOf(',');
            if (comma > 0)
            {
                try { return Convert.FromBase64String(src[(comma + 1)..]); }
                catch { return null; }
            }
        }
        if (!FileExclusionFilter.ShouldExclude(src) && File.Exists(src))
        {
            try
            {
                var info = new FileInfo(src);
                if (info.Length > 0 && info.Length <= 8 * 1024 * 1024)
                    return File.ReadAllBytes(src);
            }
            catch { }
        }
        return null;
    }

    private static XElement BuildCodeSnippetTable(string lang, List<string> codeLines)
    {
        var tc = new XElement(W + "tc",
            new XElement(W + "tcPr",
                new XElement(W + "shd", new XAttribute(W + "val", "clear"), new XAttribute(W + "color", "auto"), new XAttribute(W + "fill", "F4F6F9")),
                new XElement(W + "tcBorders",
                    new XElement(W + "left", new XAttribute(W + "val", "single"), new XAttribute(W + "sz", "18"), new XAttribute(W + "color", "2563EB")),
                    new XElement(W + "top", new XAttribute(W + "val", "single"), new XAttribute(W + "sz", "4"), new XAttribute(W + "color", "CBD5E1")),
                    new XElement(W + "right", new XAttribute(W + "val", "single"), new XAttribute(W + "sz", "4"), new XAttribute(W + "color", "CBD5E1")),
                    new XElement(W + "bottom", new XAttribute(W + "val", "single"), new XAttribute(W + "sz", "4"), new XAttribute(W + "color", "CBD5E1"))),
                new XElement(W + "tcMar",
                    new XAttribute(W + "top", "100"), new XAttribute(W + "bottom", "100"),
                    new XAttribute(W + "left", "160"), new XAttribute(W + "right", "160"))));

        if (!string.IsNullOrWhiteSpace(lang))
        {
            tc.Add(new XElement(W + "p",
                new XElement(W + "pPr", new XElement(W + "spacing", new XAttribute(W + "before", "0"), new XAttribute(W + "after", "40"))),
                new XElement(W + "r",
                    new XElement(W + "rPr",
                        new XElement(W + "rFonts", new XAttribute(W + "ascii", "Cascadia Code"), new XAttribute(W + "hAnsi", "Cascadia Code")),
                        new XElement(W + "b"),
                        new XElement(W + "sz", new XAttribute(W + "val", "16")),
                        new XElement(W + "color", new XAttribute(W + "val", "2563EB"))),
                    new XElement(W + "t", lang.ToUpperInvariant()))));
        }

        if (codeLines.Count == 0) codeLines.Add("");
        foreach (var line in codeLines)
        {
            var isComment = line.TrimStart().StartsWith("//", StringComparison.Ordinal) || line.TrimStart().StartsWith('#');
            var colorHex = isComment ? "16A34A" : "1E293B";
            tc.Add(new XElement(W + "p",
                new XElement(W + "pPr", new XElement(W + "spacing", new XAttribute(W + "before", "0"), new XAttribute(W + "after", "20"), new XAttribute(W + "line", "260"), new XAttribute(W + "lineRule", "auto"))),
                new XElement(W + "r",
                    new XElement(W + "rPr",
                        new XElement(W + "rFonts", new XAttribute(W + "ascii", "Cascadia Code"), new XAttribute(W + "hAnsi", "Cascadia Code")),
                        new XElement(W + "sz", new XAttribute(W + "val", "19")),
                        new XElement(W + "color", new XAttribute(W + "val", colorHex))),
                    new XElement(W + "t", new XAttribute(XNamespace.Xml + "space", "preserve"), line))));
        }

        return new XElement(W + "tbl",
            new XElement(W + "tblPr",
                new XElement(W + "tblW", new XAttribute(W + "w", "5000"), new XAttribute(W + "type", "pct"))),
            new XElement(W + "tr", tc));
    }

    private static XElement BuildListParagraph(string rawText, string numId, List<(string RelId, string Url)>? linkParts = null)
    {
        var p = BuildStyledParagraph(rawText, null, linkParts: linkParts);
        var pPr = p.Element(W + "pPr");
        if (pPr is null)
        {
            pPr = new XElement(W + "pPr");
            p.AddFirst(pPr);
        }
        pPr.Add(new XElement(W + "numPr",
            new XElement(W + "ilvl", new XAttribute(W + "val", "0")),
            new XElement(W + "numId", new XAttribute(W + "val", numId))));
        return p;
    }

    private static XElement BuildWordTable(List<string> rows, List<(string RelId, string Url)>? linkParts = null)
    {
        var parsedRows = rows.Select(r => r.Trim('|').Split('|').Select(c => c.Trim()).ToArray()).ToList();
        var maxCols = parsedRows.Max(r => r.Length);
        var tbl = new XElement(W + "tbl",
            new XElement(W + "tblPr",
                new XElement(W + "tblW", new XAttribute(W + "w", "5000"), new XAttribute(W + "type", "pct")),
                new XElement(W + "tblBorders",
                    new XElement(W + "top", new XAttribute(W + "val", "single"), new XAttribute(W + "sz", "6"), new XAttribute(W + "color", "94A3B8")),
                    new XElement(W + "left", new XAttribute(W + "val", "single"), new XAttribute(W + "sz", "6"), new XAttribute(W + "color", "94A3B8")),
                    new XElement(W + "bottom", new XAttribute(W + "val", "single"), new XAttribute(W + "sz", "6"), new XAttribute(W + "color", "94A3B8")),
                    new XElement(W + "right", new XAttribute(W + "val", "single"), new XAttribute(W + "sz", "6"), new XAttribute(W + "color", "94A3B8")),
                    new XElement(W + "insideH", new XAttribute(W + "val", "single"), new XAttribute(W + "sz", "4"), new XAttribute(W + "color", "CBD5E1")),
                    new XElement(W + "insideV", new XAttribute(W + "val", "single"), new XAttribute(W + "sz", "4"), new XAttribute(W + "color", "CBD5E1")))));
        for (var rIdx = 0; rIdx < parsedRows.Count; rIdx++)
        {
            var tr = new XElement(W + "tr");
            if (rIdx == 0) tr.Add(new XElement(W + "trPr", new XElement(W + "tblHeader")));
            for (var c = 0; c < maxCols; c++)
            {
                var cellText = c < parsedRows[rIdx].Length ? parsedRows[rIdx][c] : "";
                var tcPr = new XElement(W + "tcPr",
                    new XElement(W + "tcMar",
                        new XAttribute(W + "top", "60"), new XAttribute(W + "bottom", "60"),
                        new XAttribute(W + "left", "100"), new XAttribute(W + "right", "100")));
                if (rIdx == 0)
                    tcPr.Add(new XElement(W + "shd", new XAttribute(W + "val", "clear"), new XAttribute(W + "color", "auto"), new XAttribute(W + "fill", "E8EEF5")));
                tr.Add(new XElement(W + "tc", tcPr, BuildStyledParagraph(cellText, null, forceBold: rIdx == 0, linkParts: linkParts)));
            }
            tbl.Add(tr);
        }
        return tbl;
    }

    private static XElement BuildStyledParagraph(string rawText, string? styleId, bool forceBold = false, string? alignOverride = null, List<(string RelId, string Url)>? linkParts = null)
    {
        var p = new XElement(W + "p");
        XElement? pPr = null;
        if (!string.IsNullOrEmpty(styleId) || !string.IsNullOrEmpty(alignOverride))
        {
            pPr = new XElement(W + "pPr");
            if (!string.IsNullOrEmpty(styleId))
                pPr.Add(new XElement(W + "pStyle", new XAttribute(W + "val", styleId)));
            if (alignOverride is "left" or "center" or "right" or "justify")
                pPr.Add(new XElement(W + "jc", new XAttribute(W + "val", alignOverride == "justify" ? "both" : alignOverride)));
            p.Add(pPr);
        }

        var parts = Regex.Split(rawText, @"(\[[^\]]+\]\((?:https?://|mailto:)[^)]+\)|\$[^$\r\n]+\$|\[\^e\d+\]|\[\^c\d+\]|\[\^\d+\]|\*\*[^*]+\*\*|\*[^*]+\*|<u>[^<]+</u>|~~[^~]+~~|<sup>[^<]+</sup>|<sub>[^<]+</sub>|`[^`]+`)");
        foreach (var part in parts)
        {
            if (string.IsNullOrEmpty(part)) continue;
            if (part.Length >= 3 && part.StartsWith('$') && part.EndsWith('$'))
            {
                p.Add(OmmlMathConverter.LatexToOmml(part[1..^1], displayBlock: false));
                continue;
            }
            var linkMatch = Regex.Match(part, @"^\[([^\]]+)\]\(((?:https?|mailto):[^)]+)\)$");
            if (linkMatch.Success)
            {
                var label = CleanMarkdownText(linkMatch.Groups[1].Value);
                var url = linkMatch.Groups[2].Value.Trim();
                if (linkParts is not null && Uri.TryCreate(url, UriKind.Absolute, out var linkUri) &&
                    linkUri.Scheme is "http" or "https" or "mailto")
                {
                    var existingLink = linkParts.FirstOrDefault(l => string.Equals(l.Url, url, StringComparison.Ordinal));
                    var relId = existingLink.RelId;
                    if (relId is null)
                    {
                        relId = $"rIdLink{linkParts.Count + 1}";
                        linkParts.Add((relId, url));
                    }
                    p.Add(new XElement(W + "hyperlink",
                        new XAttribute(R + "id", relId),
                        new XAttribute(W + "history", "1"),
                        new XElement(W + "r",
                            new XElement(W + "rPr",
                                new XElement(W + "rStyle", new XAttribute(W + "val", "Hyperlink")),
                                new XElement(W + "color", new XAttribute(W + "val", "2563EB")),
                                new XElement(W + "u", new XAttribute(W + "val", "single"))),
                            new XElement(W + "t", new XAttribute(XNamespace.Xml + "space", "preserve"), label))));
                    continue;
                }
                p.Add(new XElement(W + "r", new XElement(W + "t", new XAttribute(XNamespace.Xml + "space", "preserve"), label)));
                continue;
            }
            var fnMatch = Regex.Match(part, @"^\[\^(\d+)\]$");
            if (fnMatch.Success)
            {
                p.Add(new XElement(W + "r",
                    new XElement(W + "rPr",
                        new XElement(W + "rStyle", new XAttribute(W + "val", "FootnoteReference")),
                        new XElement(W + "vertAlign", new XAttribute(W + "val", "superscript"))),
                    new XElement(W + "footnoteReference", new XAttribute(W + "id", fnMatch.Groups[1].Value))));
                continue;
            }
            var enMatch = Regex.Match(part, @"^\[\^e(\d+)\]$");
            if (enMatch.Success)
            {
                p.Add(new XElement(W + "r",
                    new XElement(W + "rPr",
                        new XElement(W + "rStyle", new XAttribute(W + "val", "EndnoteReference")),
                        new XElement(W + "vertAlign", new XAttribute(W + "val", "superscript"))),
                    new XElement(W + "endnoteReference", new XAttribute(W + "id", enMatch.Groups[1].Value))));
                continue;
            }
            var cmMatch = Regex.Match(part, @"^\[\^c(\d+)\]$");
            if (cmMatch.Success)
            {
                p.Add(new XElement(W + "commentRangeStart", new XAttribute(W + "id", cmMatch.Groups[1].Value)));
                p.Add(new XElement(W + "r",
                    new XElement(W + "rPr",
                        new XElement(W + "rStyle", new XAttribute(W + "val", "CommentReference"))),
                    new XElement(W + "commentReference", new XAttribute(W + "id", cmMatch.Groups[1].Value))));
                p.Add(new XElement(W + "commentRangeEnd", new XAttribute(W + "id", cmMatch.Groups[1].Value)));
                continue;
            }
            var isBold = forceBold;
            var isItalic = false;
            var isUnderline = false;
            var isStrike = false;
            var isCode = false;
            string? vert = null;
            var content = part;

            if (part.StartsWith("**", StringComparison.Ordinal) && part.EndsWith("**", StringComparison.Ordinal) && part.Length > 4)
            {
                isBold = true;
                content = part[2..^2];
            }
            else if (part.StartsWith('*') && part.EndsWith('*') && part.Length > 2)
            {
                isItalic = true;
                content = part[1..^1];
            }
            else if (part.StartsWith("<u>", StringComparison.OrdinalIgnoreCase) && part.EndsWith("</u>", StringComparison.OrdinalIgnoreCase) && part.Length > 7)
            {
                isUnderline = true;
                content = part[3..^4];
            }
            else if (part.StartsWith("~~", StringComparison.Ordinal) && part.EndsWith("~~", StringComparison.Ordinal) && part.Length > 4)
            {
                isStrike = true;
                content = part[2..^2];
            }
            else if (part.StartsWith("<sup>", StringComparison.OrdinalIgnoreCase) && part.EndsWith("</sup>", StringComparison.OrdinalIgnoreCase) && part.Length > 11)
            {
                vert = "superscript";
                content = part[5..^6];
            }
            else if (part.StartsWith("<sub>", StringComparison.OrdinalIgnoreCase) && part.EndsWith("</sub>", StringComparison.OrdinalIgnoreCase) && part.Length > 11)
            {
                vert = "subscript";
                content = part[5..^6];
            }
            else if (part.StartsWith('`') && part.EndsWith('`') && part.Length > 2)
            {
                isCode = true;
                content = part[1..^1];
            }

            var run = new XElement(W + "r");
            if (isBold || isItalic || isUnderline || isStrike || isCode || vert is not null)
            {
                var rPr = new XElement(W + "rPr");
                if (isCode)
                {
                    rPr.Add(new XElement(W + "rFonts", new XAttribute(W + "ascii", "Cascadia Code"), new XAttribute(W + "hAnsi", "Cascadia Code")));
                    rPr.Add(new XElement(W + "shd", new XAttribute(W + "val", "clear"), new XAttribute(W + "color", "auto"), new XAttribute(W + "fill", "F1F5F9")));
                }
                if (isBold) rPr.Add(new XElement(W + "b"));
                if (isItalic) rPr.Add(new XElement(W + "i"));
                if (isUnderline) rPr.Add(new XElement(W + "u", new XAttribute(W + "val", "single")));
                if (isStrike) rPr.Add(new XElement(W + "strike"));
                if (vert is not null) rPr.Add(new XElement(W + "vertAlign", new XAttribute(W + "val", vert)));
                run.Add(rPr);
            }
            run.Add(new XElement(W + "t", new XAttribute(XNamespace.Xml + "space", "preserve"), content));
            p.Add(run);
        }
        return p;
    }

    internal static string CleanMarkdownText(string text)
    {
        var s = LatexMathRenderer.RenderInlineTextWithMath(text);
        s = Regex.Replace(s, @"\*\*([^*]+)\*\*", "$1");
        s = Regex.Replace(s, @"\*([^*]+)\*", "$1");
        s = Regex.Replace(s, @"<(?:u|sup|sub|span[^>]*)>([\s\S]*?)</(?:u|sup|sub|span)>", "$1", RegexOptions.IgnoreCase);
        s = Regex.Replace(s, @"~~([^~]+)~~", "$1");
        s = Regex.Replace(s, @"`([^`]+)`", "$1");
        return s;
    }

    private static string BuildFootnotesXml(IReadOnlyList<DocxFootnote> footnotes, string fontEsc, int szHalfPts)
    {
        var sb = new StringBuilder();
        sb.AppendLine("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>");
        sb.AppendLine("<w:footnotes xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\">");
        sb.AppendLine("  <w:footnote w:type=\"separator\" w:id=\"-1\"><w:p><w:r><w:separator/></w:r></w:p></w:footnote>");
        sb.AppendLine("  <w:footnote w:type=\"continuationSeparator\" w:id=\"0\"><w:p><w:r><w:continuationSeparator/></w:r></w:p></w:footnote>");
        var fnSz = Math.Max(16, szHalfPts - 4);
        foreach (var fn in footnotes)
        {
            sb.AppendLine($"  <w:footnote w:id=\"{fn.Id}\"><w:p><w:r><w:rPr><w:rFonts w:ascii=\"{fontEsc}\" w:hAnsi=\"{fontEsc}\"/><w:sz w:val=\"{fnSz}\"/></w:rPr><w:t>{WebUtility.HtmlEncode(fn.Text)}</w:t></w:r></w:p></w:footnote>");
        }
        sb.AppendLine("</w:footnotes>");
        return sb.ToString();
    }

    private static string BuildEndnotesXml(IReadOnlyList<DocxFootnote> endnotes, string fontEsc, int szHalfPts)
    {
        var sb = new StringBuilder();
        sb.AppendLine("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>");
        sb.AppendLine("<w:endnotes xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\">");
        sb.AppendLine("  <w:endnote w:type=\"separator\" w:id=\"-1\"><w:p><w:r><w:separator/></w:r></w:p></w:endnote>");
        sb.AppendLine("  <w:endnote w:type=\"continuationSeparator\" w:id=\"0\"><w:p><w:r><w:continuationSeparator/></w:r></w:p></w:endnote>");
        var fnSz = Math.Max(16, szHalfPts - 4);
        foreach (var fn in endnotes)
        {
            sb.AppendLine($"  <w:endnote w:id=\"{fn.Id}\"><w:p><w:r><w:rPr><w:rFonts w:ascii=\"{fontEsc}\" w:hAnsi=\"{fontEsc}\"/><w:sz w:val=\"{fnSz}\"/></w:rPr><w:t>{WebUtility.HtmlEncode(fn.Text)}</w:t></w:r></w:p></w:endnote>");
        }
        sb.AppendLine("</w:endnotes>");
        return sb.ToString();
    }

    private static string BuildCommentsXml(IReadOnlyList<DocxComment> comments, string fontEsc, int szHalfPts)
    {
        var sb = new StringBuilder();
        sb.AppendLine("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>");
        sb.AppendLine("<w:comments xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\">");
        var dateText = DateTime.UtcNow.ToString("yyyy-MM-ddTHH:mm:ssZ", CultureInfo.InvariantCulture);
        foreach (var cm in comments)
        {
            sb.AppendLine($"  <w:comment w:id=\"{cm.Id}\" w:author=\"{WebUtility.HtmlEncode(cm.Author)}\" w:date=\"{dateText}\"><w:p><w:r><w:rPr><w:rFonts w:ascii=\"{fontEsc}\" w:hAnsi=\"{fontEsc}\"/><w:sz w:val=\"{szHalfPts}\"/></w:rPr><w:t>{WebUtility.HtmlEncode(cm.Text)}</w:t></w:r></w:p></w:comment>");
        }
        sb.AppendLine("</w:comments>");
        return sb.ToString();
    }

    private static string FormatLatexLine(string line, Dictionary<int, string> fnDict, Dictionary<int, string>? enDict = null)
    {
        var sb = new StringBuilder();
        var parts = Regex.Split(line, @"(\[[^\]]+\]\((?:https?://|mailto:)[^)]+\)|\$[^$\r\n]+\$|\[\^e\d+\]|\[\^c\d+\]|\[\^\d+\])");
        foreach (var p in parts)
        {
            if (p.Length >= 3 && p.StartsWith('$') && p.EndsWith('$'))
            {
                sb.Append(p);
                continue;
            }
            var lm = Regex.Match(p, @"^\[([^\]]+)\]\(((?:https?|mailto):[^)]+)\)$");
            if (lm.Success)
            {
                var href = lm.Groups[2].Value.Trim().Replace("%", "\\%", StringComparison.Ordinal).Replace("#", "\\#", StringComparison.Ordinal);
                sb.Append($"\\href{{{href}}}{{{EscapeLatex(CleanMarkdownText(lm.Groups[1].Value))}}}");
                continue;
            }
            var em = Regex.Match(p, @"^\[\^e(\d+)\]$");
            if (em.Success && enDict is not null && int.TryParse(em.Groups[1].Value, out var eid) && enDict.TryGetValue(eid, out var enText))
            {
                sb.Append($"\\endnote{{{EscapeLatex(enText)}}}");
                continue;
            }
            var cm = Regex.Match(p, @"^\[\^c(\d+)\]$");
            if (cm.Success)
            {
                // Comments have no LaTeX-native equivalent; keep a visible marker.
                sb.Append($"\\textsuperscript{{[comment {cm.Groups[1].Value}]}}");
                continue;
            }
            var m = Regex.Match(p, @"^\[\^(\d+)\]$");
            if (m.Success && int.TryParse(m.Groups[1].Value, out var id) && fnDict.TryGetValue(id, out var fnText))
                sb.Append($"\\footnote{{{EscapeLatex(fnText)}}}");
            else
                sb.Append(EscapeLatex(CleanMarkdownText(p)));
        }
        return sb.ToString();
    }

    private static string EscapeLatex(string s) => (s ?? "")
        .Replace("\\", "\\textbackslash{}", StringComparison.Ordinal)
        .Replace("&", "\\&", StringComparison.Ordinal)
        .Replace("%", "\\%", StringComparison.Ordinal)
        .Replace("#", "\\#", StringComparison.Ordinal)
        .Replace("_", "\\_", StringComparison.Ordinal)
        .Replace("{", "\\{", StringComparison.Ordinal)
        .Replace("}", "\\}", StringComparison.Ordinal);

    private static int Twips(double inches) => Math.Clamp((int)Math.Round(inches * 1440.0), 360, 4320);

    private static bool IsMarkdownTableSeparator(string rowLine) =>
        rowLine.Trim('|').Replace('|', ' ').Replace('-', ' ').Replace(':', ' ').Trim().Length == 0;

    private static void WriteZipText(ZipArchive zip, string entryName, string text)
    {
        var entry = zip.CreateEntry(entryName);
        using var sw = new StreamWriter(entry.Open(), new UTF8Encoding(false));
        sw.Write(text);
    }
}
