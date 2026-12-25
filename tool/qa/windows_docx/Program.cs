using System.IO.Compression;
using System.Text;
using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;

const string word = "http://schemas.openxmlformats.org/wordprocessingml/2006/main";
const string strictWord = "http://purl.oclc.org/ooxml/wordprocessingml/main";
const string docxType = "application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml";
const string workbookType = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml";
const string limit = "reading limits";
const string invalid = "invalid or damaged";
var cases = new (string Name, Action Test)[]
{
    ("Heading/run/table structure and ordered sections", () =>
    {
        var document = Read(Body(Paragraph("Overview", "Heading1") +
            "<w:p><w:r><w:t>Real</w:t></w:r><w:r><w:t xml:space='preserve'> text</w:t><w:tab/><w:t>left</w:t><w:br/><w:t>right</w:t></w:r></w:p>" +
            Paragraph("Inventory", "Heading2") + Table(Row("Part", "Count", header: true), Row("Red bolts", "42"))));
        Require(!document.HasOmissions && document.Sections.Count == 2, "Expected two intact sections.");
        Require(document.Sections[0].Blocks.SequenceEqual(new DocxBlock[]
        {
            new DocxParagraph("Overview", 1), new DocxParagraph("Real text\tleft\nright", 0),
        }), "Heading, whitespace and run order must be stable.");
        Require(document.Sections[1].Blocks[0] is DocxParagraph { Text: "Inventory", HeadingLevel: 2 }, "Second heading was lost.");
        var table = (DocxTable)document.Sections[1].Blocks[1];
        Require(table.Rows.Count == 2 && table.Rows[0].IsHeader && !table.Rows[1].IsHeader &&
            table.Rows[1].Cells.SequenceEqual(new[] { "Red bolts", "42" }), "Cell order/header mismatch.");
    }),
    ("Find wraps between sections and only searches visible text within each paragraph or cell", () =>
    {
        var document = Read(Body(Paragraph("Night shift", "Title") + Paragraph("Gold anchor", "Heading2") +
            Table(Row("Control panel", "Red bolts"))));
        Require(document.Find("RED BOLTS", 1, default) == 2 && document.Find("night shift", 2, default) == 1 &&
            document.Find("panelRed", 1, default) is null && document.Find("no such phrase", 1, default) is null,
            "Expected exact case-insensitive local matches and no synthetic across-cell match.");
    }),
    ("A headerless body splits without losing a paragraph", () =>
    {
        var count = DocxBodyReader.MaxSectionBlocks + 1;
        var document = Read(Body(string.Concat(Enumerable.Range(1, count).Select(i => Paragraph($"Line {i}")))));
        Require(document.Sections.Count == 2 && document.Sections[0].Blocks.Count == count - 1 &&
            document.Sections[1].TextRuns.Single() == $"Line {count}", "Block split dropped or reordered text.");
    }),
    ("Strict WordprocessingML and a non-default main part resolve through package metadata", () =>
    {
        var xml = Body("<w:p><w:pPr><w:outlineLvl w:val='2'/></w:pPr><w:r><w:t>Strict heading</w:t></w:r></w:p>").Replace(word, strictWord);
        using var stream = Package(xml, part: "content/report.xml", strict: true);
        Require(DocxBodyReader.Read("Preview.DOCX", stream, default).Sections.Single().Blocks.Single() ==
            new DocxParagraph("Strict heading", 3), "Strict main part or outline not recognized.");
    }),
    ("Unsupported runs and complex tables disclose omissions; hyperlink labels stay inert", () =>
    {
        var xml = Body("<w:p><w:hyperlink><w:r><w:t>Label only</w:t></w:r></w:hyperlink><w:r><w:drawing/></w:r>" +
            "<w:r><w:rPr><w:vanish/></w:rPr><w:t>Not shown</w:t></w:r><w:ins><w:r><w:t>Inserted</w:t></w:r></w:ins></w:p>" +
            "<w:tbl><w:tr><w:tc><w:tcPr><w:gridSpan w:val='2'/></w:tcPr>" + Paragraph("Merged") + "</w:tc></w:tr></w:tbl>");
        using var stream = Package(xml, extra: ("word/_rels/document.xml.rels", "deliberately unusable, not read"));
        var document = DocxBodyReader.Read("Preview.docx", stream, default);
        Require(document.HasOmissions && document.Sections.Single().TextRuns.SequenceEqual(new[] { "Label only" }), "Unsupported semantics were flattened or undisclosed.");
    }),
    ("Body missing or duplicated rejects", () =>
    {
        Reject($"<w:document xmlns:w='{word}'/>", invalid);
        Reject($"<w:document xmlns:w='{word}'><w:body/><w:body/></w:document>", invalid);
    }),
    ("Wrong namespace and malformed text reject", () =>
    {
        Reject(Body(Paragraph("Not Word")).Replace(word, "urn:wrong"), invalid);
        Reject(Body("<w:p><w:r><w:t>Incomplete"), invalid);
        Reject(Body("<w:p><w:r><w:t><w:p/></w:t></w:r></w:p>"), invalid);
    }),
    ("An empty or entirely omitted body does not pretend to be readable", () => Reject(Body("<w:p/><w:sdt/>"), "No readable DOCX")),
    ("Main XML DTDs are disallowed", () => Reject("<!DOCTYPE w:document [<!ENTITY sample 'ignored'>]>" + Body(Paragraph("Text")), invalid)),
    ("Renamed workbook cannot be read as DOCX", () =>
    {
        using var bytes = Package(Body(Paragraph("Text")), contentType: workbookType);
        Throws(() => DocxBodyReader.Read("Renamed.docx", bytes, default), "do not match DOCX");
    }),
    ("Compound and malformed containers give distinct recovery", () =>
    {
        using var compound = new MemoryStream([0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1]);
        using var corrupt = new MemoryStream("this is not a Word document"u8.ToArray());
        Throws(() => DocxBodyReader.Read("Protected.docx", compound, default), "password-protected");
        Throws(() => DocxBodyReader.Read("Broken.docx", corrupt, default), invalid);
    }),
    ("Oversize expanded main part, excessive depth, and excessive nodes are bounded", () =>
    {
        Reject(Body(new string(' ', DocxBodyReader.MaxMainPartBytes)), limit);
        Reject(Body(string.Concat(Enumerable.Repeat("<w:sdt>", DocxBodyReader.MaxDepth)) +
            string.Concat(Enumerable.Repeat("</w:sdt>", DocxBodyReader.MaxDepth))), limit);
        Reject(Body(string.Concat(Enumerable.Repeat("<w:sdt/>", DocxBodyReader.MaxNodes))), limit);
    }),
    ("Paragraph, cell, table width and table height bounds give explicit results", () =>
    {
        Reject(Body(Paragraph(new string('a', DocxBodyReader.MaxParagraphChars + 1))), limit);
        Reject(Body(Table(Row(new string('b', DocxBodyReader.MaxCellChars + 1), "value"))), limit);
        var column = $"<w:tc>{Paragraph("x")}</w:tc>";
        Reject(Body(Table($"<w:tr>{string.Concat(Enumerable.Repeat(column, DocxBodyReader.MaxTableColumns + 1))}</w:tr>")), limit);
        Reject(Body(Table(Enumerable.Repeat(Row("a", "b"), DocxBodyReader.MaxTableRows + 1).ToArray())), limit);
    }),
    ("Total body and visible text budgets forbid silent truncation", () =>
    {
        Reject(Body(string.Concat(Enumerable.Repeat("<w:p/>", DocxBodyReader.MaxBodyBlocks + 1))), limit);
        var text = Paragraph(new string('x', DocxBodyReader.MaxParagraphChars));
        Reject(Body(string.Concat(Enumerable.Repeat(text, DocxBodyReader.MaxDocumentChars / DocxBodyReader.MaxParagraphChars + 1))), limit);
    }),
    ("Caller retains stream position, ownership and unchanged bytes on success and rejection", () =>
    {
        foreach (var xml in new[] { Body(Paragraph("Document")), "<broken" })
        {
            using var source = Package(xml);
            var before = source.ToArray();
            source.Position = 53;
            if (xml.StartsWith("<broken")) Throws(() => DocxBodyReader.Read("Preview.docx", source, default), invalid);
            else _ = DocxBodyReader.Read("Preview.docx", source, default);
            Require(source.CanRead && source.Position == 53 && source.ToArray().SequenceEqual(before), "Source ownership or integrity changed.");
        }
    }),
    ("Cancelled parsing and Find propagate without a partial result", () =>
    {
        using var bytes = Package(Body(Paragraph("Document")));
        bytes.Position = 10;
        using var cts = new CancellationTokenSource();
        cts.Cancel();
        Cancelled(() => DocxBodyReader.Read("Preview.docx", bytes, cts.Token));
        Require(bytes.Position == 10, "Cancellation moved the source.");
        Cancelled(() => Read(Body(Paragraph("Document"))).Find("None", 1, cts.Token));
    }),
    ("Document state uses format-correct labels and DOCX requires explicit opt-in", () =>
    {
        var path = Path.GetFullPath("Preview.DOCX");
        Throws(() => FileReference.FromPath(path), "supports PDF files");
        var docx = new DocumentState(FileReference.FromPath(path, allowDocx: true), "hash", 2, 3, 0);
        var pdf = new DocumentState(FileReference.FromPath(Path.GetFullPath("Preview.pdf")), "hash", 2, 3, 0);
        Require(docx.PageLabel == "Section 2 of 3" && docx.ResumeLabel == "Continue on section 2" &&
            pdf.PageLabel == "Page 2 of 3" && pdf.ResumeLabel == "Continue on page 2", "Anchor language differs from the format.");
        Throws(() => FileReference.FromPath(Path.GetFullPath("password list.docx"), allowDocx: true), "privacy rules");
    }),
};

var passed = 0;
foreach (var (name, test) in cases)
{
    try { test(); Console.WriteLine($"PASS {name}"); passed++; }
    catch (Exception error) { Console.Error.WriteLine($"FAIL {name}: {error}"); }
}
Console.WriteLine($"{passed}/{cases.Length} DOCX body and document contract cases passed (host only).");
return passed == cases.Length ? 0 : 1;

static string Body(string content) => $"<w:document xmlns:w='{word}'><w:body>{content}<w:sectPr/></w:body></w:document>";
static string Paragraph(string content, string? style = null) =>
    $"<w:p>{(style is null ? "" : $"<w:pPr><w:pStyle w:val='{style}'/></w:pPr>")}<w:r><w:t>{content}</w:t></w:r></w:p>";
static string Row(string a, string b, bool header = false) =>
    $"<w:tr>{(header ? "<w:trPr><w:tblHeader/></w:trPr>" : "")}<w:tc>{Paragraph(a)}</w:tc><w:tc>{Paragraph(b)}</w:tc></w:tr>";
static string Table(params string[] rows) => $"<w:tbl>{string.Concat(rows)}</w:tbl>";
static DocxDocument Read(string xml) { using var bytes = Package(xml); return DocxBodyReader.Read("Preview.docx", bytes, default); }
static void Reject(string xml, string message) => Throws(() => Read(xml), message);
static void Throws(Action act, string message)
{
    try { act(); }
    catch (ReaderException error) when (error.Message.Contains(message, StringComparison.Ordinal)) { return; }
    throw new InvalidOperationException($"Expected actionable ReaderException containing '{message}'.");
}
static void Cancelled(Action act)
{
    try { act(); }
    catch (OperationCanceledException) { return; }
    throw new InvalidOperationException("Expected cancellation.");
}
static void Require(bool value, string message) { if (!value) throw new InvalidOperationException(message); }
static MemoryStream Package(string xml, string part = "word/document.xml", string contentType = docxType, bool strict = false,
    (string Name, string Text)? extra = null)
{
    var relation = strict ? "http://purl.oclc.org/ooxml/officeDocument/relationships/officeDocument"
        : "http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument";
    var bytes = new MemoryStream();
    using (var package = new ZipArchive(bytes, ZipArchiveMode.Create, leaveOpen: true))
    {
        Add("[Content_Types].xml", $"<Types xmlns='http://schemas.openxmlformats.org/package/2006/content-types'><Override PartName='/{part}' ContentType='{contentType}'/></Types>");
        Add("_rels/.rels", $"<Relationships xmlns='http://schemas.openxmlformats.org/package/2006/relationships'><Relationship Id='rId1' Type='{relation}' Target='{part}'/></Relationships>");
        Add(part, xml);
        if (extra is { } optional) Add(optional.Name, optional.Text);
        void Add(string name, string text)
        {
            using var writer = new StreamWriter(package.CreateEntry(name, CompressionLevel.Fastest).Open(), new UTF8Encoding(false));
            writer.Write(text);
        }
    }
    bytes.Position = 0;
    return bytes;
}
