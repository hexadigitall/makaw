using System.IO.Compression;
using System.Text;
using Makaw.Desktop.Platform;

const string wordType = "application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml";
const string sheetType = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml";
const string slideType = "application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml";
const string macroWordType = "application/vnd.ms-word.document.macroEnabled.main+xml";
const string relation = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument";
const string strictRelation = "http://purl.oclc.org/ooxml/officeDocument/relationships/officeDocument";
const string wordPart = "word/document.xml";

var cases = new (string Label, Action Test)[]
{
    ("DOCX resolves its package relationship", () => Match("Report.DOCX", OfficeFileKind.Docx, wordType, wordPart)),
    ("XLSX resolves a nonstandard main part location", () => Match("Ledger.xlsx", OfficeFileKind.Xlsx, sheetType, "custom/main.xml")),
    ("PPTX accepts the strict internal relationship form", () => Match("Deck.pptx", OfficeFileKind.Pptx, slideType, "ppt/presentation.xml", strict: true)),
    ("An extension cannot disguise a different OOXML family", () => Expect("Report.docx", Package(sheetType, "xl/workbook.xml"), OfficeProbeState.FormatMismatch)),
    ("A macro main content type is not accepted as DOCX", () => Expect("Report.docx", Package(macroWordType, wordPart), OfficeProbeState.FormatMismatch)),
    ("DOC, XLS and PPT are separate legacy routes without reading bytes", () =>
    {
        NoRead("Report.doc", OfficeFileKind.Doc, OfficeProbeState.LegacyAdapterRequired);
        NoRead("Ledger.xls", OfficeFileKind.Xls, OfficeProbeState.LegacyAdapterRequired);
        NoRead("Deck.ppt", OfficeFileKind.Ppt, OfficeProbeState.LegacyAdapterRequired);
    }),
    ("Google Docs, Sheets and Slides placeholders are not opened as local content", () =>
    {
        foreach (var file in new[] { "Report.gdoc", "Ledger.gsheet", "Deck.gslides" })
            NoRead(file, OfficeFileKind.GoogleLink, OfficeProbeState.ProviderLink);
    }),
    ("Macro extensions and other file types are not opened by this probe", () =>
    {
        foreach (var file in new[] { "Report.docm", "Ledger.xlsm", "Deck.pptm" })
            NoRead(file, OfficeFileKind.MacroEnabled, OfficeProbeState.MacroEnabled);
        NoRead("Ledger.csv", OfficeFileKind.Unknown, OfficeProbeState.Unsupported);
    }),
    ("Privacy exclusions run before format routing or byte access", () =>
    {
        foreach (var file in new[] { "Passwords.xlsx", "~$Report.docx", ".env", "desktop.ini" })
            NoRead(file, OfficeFileKind.Unknown, OfficeProbeState.Excluded);
    }),
    ("A modern extension with an OLE compound header is not assumed to be OOXML", () =>
        Expect("Deck.pptx", new MemoryStream([0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1]), OfficeProbeState.CompoundContainer)),
    ("Plain and truncated input do not look like usable OOXML", () =>
    {
        Expect("Deck.pptx", new MemoryStream(Encoding.UTF8.GetBytes("not a zip archive")), OfficeProbeState.UnusableMetadata);
        Expect("Report.docx", new MemoryStream([0x50, 0x4b, 0x03, 0x04, 0, 0, 0, 0]), OfficeProbeState.UnusableMetadata);
    }),
    ("Absent relationships, main parts or content type overrides cannot pass", () =>
    {
        Expect("Report.docx", Zip(("[Content_Types].xml", Types(wordType, wordPart)), (wordPart, "unused")), OfficeProbeState.UnusableMetadata);
        Expect("Report.docx", Package(wordType, wordPart, includeMain: false), OfficeProbeState.UnusableMetadata);
        Expect("Report.docx", Package(wordType, wordPart, types: Types(wordType, "word/other.xml")), OfficeProbeState.UnusableMetadata);
    }),
    ("An external target and non-applicable target mode are rejected", () =>
    {
        Expect("Report.docx", Package(wordType, wordPart, relationships: Relations(Rel("https://example.invalid/report.xml", mode: "External"))), OfficeProbeState.UnusableMetadata);
        Expect("Report.docx", Package(wordType, wordPart, relationships: Relations(Rel(wordPart, mode: "Unknown"))), OfficeProbeState.UnusableMetadata);
    }),
    ("Traversal, URL and ambiguous URI target forms are not resolved", () =>
    {
        foreach (var target in new[] { "word/../document.xml", "//server/share.xml", "word/%2E%2E/document.xml", "word/document.xml?query", "C:/document.xml", "word\\document.xml" })
            Expect("Report.docx", Package(wordType, target), OfficeProbeState.UnusableMetadata);
    }),
    ("Duplicate parts, office relationships and matching type overrides cannot pass", () =>
    {
        Expect("Report.docx", Package(wordType, wordPart, additional: [("WORD/DOCUMENT.XML", "duplicate")]), OfficeProbeState.UnusableMetadata);
        Expect("Report.docx", Package(wordType, wordPart, relationships: Relations(Rel(wordPart) + Rel(wordPart, id: "rId2"))), OfficeProbeState.UnusableMetadata);
        Expect("Report.docx", Package(wordType, wordPart, types: Types(wordType, wordPart, duplicate: true)), OfficeProbeState.UnusableMetadata);
    }),
    ("Prohibited DTDs, malformed XML and wrong namespaces do not pass", () =>
    {
        var dtd = "<!DOCTYPE Types [<!ENTITY x SYSTEM 'file:///not-read.xml'>]>";
        Expect("Report.docx", Package(wordType, wordPart, types: dtd + Types(wordType, wordPart)), OfficeProbeState.UnusableMetadata);
        Expect("Report.docx", Package(wordType, wordPart, types: "<Types>"), OfficeProbeState.UnusableMetadata);
        Expect("Report.docx", Package(wordType, wordPart, types: Types(wordType, wordPart).Replace("http://schemas.openxmlformats.org/package/2006/content-types", "urn:test")), OfficeProbeState.UnusableMetadata);
    }),
    ("Oversized expanded metadata and excessive ZIP entry counts are bounded", () =>
    {
        Expect("Report.docx", Package(wordType, wordPart, types: Types(wordType, wordPart) + new string(' ', OfficePackageProbe.MaxMetadataBytes)), OfficeProbeState.LimitExceeded);
        var entries = Enumerable.Range(1, OfficePackageProbe.MaxEntries).Select(i => ($"misc/{i}.xml", "")).ToArray();
        Expect("Report.docx", Package(wordType, wordPart, additional: entries), OfficeProbeState.LimitExceeded);
    }),
    ("The source archive size cap is checked before opening it", () =>
    {
        using var oversized = new ClaimedLargeSource();
        Require(OfficePackageProbe.Inspect("Report.docx", oversized).State == OfficeProbeState.LimitExceeded, "Expected archive size guard.");
    }),
    ("Cancellation propagates and caller retains an unchanged stream and position", () =>
    {
        using var bytes = Package(wordType, wordPart);
        bytes.Position = 11;
        using var cancel = new CancellationTokenSource();
        cancel.Cancel();
        try { OfficePackageProbe.Inspect("Report.docx", bytes, cancel.Token); throw new Exception("Expected cancellation."); }
        catch (OperationCanceledException) { }
        Require(bytes.Position == 11 && bytes.CanRead, "Cancelled probe altered stream ownership or position.");
    }),
};

var passed = 0;
foreach (var (label, test) in cases)
{
    try { test(); Console.WriteLine($"PASS {label}"); passed++; }
    catch (Exception error) { Console.Error.WriteLine($"FAIL {label}: {error}"); }
}
Console.WriteLine($"{passed}/{cases.Length} Windows Office package routing cases passed (host only).");
return passed == cases.Length ? 0 : 1;

void Match(string name, OfficeFileKind kind, string contentType, string part, bool strict = false)
{
    using var bytes = Package(contentType, part, relationships: strict ? Relations(Rel("/" + part, strictRelation, "Internal")) : null);
    var before = bytes.ToArray();
    bytes.Position = 6;
    var result = OfficePackageProbe.Inspect(name, bytes);
    Require(result == new OfficeProbeResult(kind, OfficeProbeState.MatchingMetadata, part), $"Unexpected result: {result}");
    Require(bytes.CanRead && bytes.Position == 6 && bytes.ToArray().SequenceEqual(before), "Probe changed or disposed the source.");
}

static void Expect(string name, MemoryStream stream, OfficeProbeState state)
{
    using (stream)
    {
        stream.Position = 2;
        var actual = OfficePackageProbe.Inspect(name, stream);
        Require(actual.State == state && actual.MainPart is null && stream.Position == 2, $"Expected {state} without a part for {name}, got {actual}.");
    }
}

static void NoRead(string name, OfficeFileKind kind, OfficeProbeState state)
{
    var closed = new MemoryStream();
    closed.Dispose();
    Require(OfficePackageProbe.Inspect(name, closed) == new OfficeProbeResult(kind, state), $"Wrong non-content route for {name}.");
}

MemoryStream Package(string contentType, string part, string? relationships = null, string? types = null,
    bool includeMain = true, (string Name, string Content)[]? additional = null)
{
    var entries = new List<(string, string)> { ("[Content_Types].xml", types ?? Types(contentType, part)), ("_rels/.rels", relationships ?? Relations(Rel(part))) };
    if (includeMain) entries.Add((part, "<not-a-real-office-document/>")); // Metadata fixtures only; main parts are deliberately not parsed.
    if (additional is not null) entries.AddRange(additional);
    return Zip(entries.ToArray());
}

static string Types(string contentType, string part, bool duplicate = false)
{
    var entry = $"<Override PartName=\"/{part}\" ContentType=\"{contentType}\"/>";
    return $"<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">{entry}{(duplicate ? entry : "")}</Types>";
}

static string Relations(string inner) => $"<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">{inner}</Relationships>";
static string Rel(string target, string type = relation, string? mode = null, string id = "rId1") =>
    $"<Relationship Id=\"{id}\" Type=\"{type}\" Target=\"{target}\"{(mode is null ? "" : $" TargetMode=\"{mode}\"")}/>";

static MemoryStream Zip(params (string Name, string Content)[] entries)
{
    var bytes = new MemoryStream();
    using (var zip = new ZipArchive(bytes, ZipArchiveMode.Create, leaveOpen: true))
        foreach (var entry in entries)
        {
            using var writer = new StreamWriter(zip.CreateEntry(entry.Name, CompressionLevel.Fastest).Open(), new UTF8Encoding(false));
            writer.Write(entry.Content);
        }
    bytes.Position = 0;
    return bytes;
}

static void Require(bool condition, string message) { if (!condition) throw new InvalidOperationException(message); }

sealed class ClaimedLargeSource : MemoryStream
{
    public override long Length => OfficePackageProbe.MaxArchiveBytes + 1;
    public override long Position { get => throw new InvalidOperationException("Size guard did not run first."); set => throw new InvalidOperationException("Size guard did not run first."); }
}
