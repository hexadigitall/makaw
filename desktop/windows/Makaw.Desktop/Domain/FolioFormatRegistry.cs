namespace Makaw.Desktop.Domain;

internal enum FolioCategory
{
    PdfPrint,
    DocsWriter,
    SheetsData,
    SlidesDecks,
    MarkupWeb,
    BooksComics,
    ScriptNotes,
    MailPim,
    VectorCad,
    Archive,
    Other,
}

internal enum FolioFormatTier
{
    NativeCrud,
    StructuredConvert,
    BinaryRecovery,
    FailClosedGuard,
}

internal enum FolioStudioKind
{
    Pdf,
    Docs,
    Sheets,
    Slides,
    Latex,
    Shelf,
    Comic,
    Jot,
    MailPim,
    VectorCad,
    Archive,
    Recovery,
}

internal sealed record FolioFormatInfo(
    string Extension,
    FolioCategory Category,
    string FilterKey,
    string Badge,
    string AccentHex,
    string Label,
    FolioFormatTier Tier,
    FolioStudioKind Studio,
    bool CanNativeSave);

/// <summary>
/// O(1) static registry mapping all 168 Makaw Folio document format tokens (plus developer/archive aliases)
/// into semantic categories, UI filter keys, badges, and honest 4-tier CRUD/Open/Save capabilities.
/// </summary>
internal static class FolioFormatRegistry
{
    private static readonly Dictionary<string, FolioFormatInfo> _specs = BuildSpecs();

    private static readonly FolioFormatInfo _fallback = new(
        "",
        FolioCategory.Other,
        "Other",
        "FILE",
        "#64748B",
        "Document",
        FolioFormatTier.BinaryRecovery,
        FolioStudioKind.Recovery,
        false);

    internal static int Count => _specs.Count;
    internal static IReadOnlyCollection<string> AllExtensions => _specs.Keys;

    private static Dictionary<string, FolioFormatInfo> BuildSpecs()
    {
        var map = new Dictionary<string, FolioFormatInfo>(StringComparer.OrdinalIgnoreCase);

        void Add(
            FolioCategory category,
            string filterKey,
            string accentHex,
            string label,
            FolioFormatTier tier,
            FolioStudioKind studio,
            bool canNativeSave,
            params string[] extensions)
        {
            foreach (var raw in extensions)
            {
                var ext = raw.Trim().TrimStart('.').ToLowerInvariant();
                var badge = ext switch
                {
                    "pdfa" => "PDF/A",
                    "pdfx" => "PDF/X",
                    "pdfe" => "PDF/E",
                    "pdfua" => "PDF/UA",
                    "markdown" => "MD",
                    "asciidoc" => "ADOC",
                    "mediawiki" => "WIKI",
                    _ => ext.ToUpperInvariant(),
                };
                map[ext] = new FolioFormatInfo(ext, category, filterKey, badge, accentHex, label, tier, studio, canNativeSave);
            }
        }

        // Category 1: Fixed-Layout, PDF Family & Print Specs (12)
        Add(FolioCategory.PdfPrint, "Docs", "#EF4444", "PDF Document", FolioFormatTier.NativeCrud, FolioStudioKind.Pdf, true,
            "pdf", "pdfa", "pdfx", "pdfe", "pdfua");
        Add(FolioCategory.PdfPrint, "Docs", "#F87171", "PDF Form Data", FolioFormatTier.NativeCrud, FolioStudioKind.Pdf, true,
            "fdf", "xfdf");
        Add(FolioCategory.PdfPrint, "Docs", "#FB7185", "Fixed Paper (XPS)", FolioFormatTier.StructuredConvert, FolioStudioKind.Pdf, false,
            "xps", "oxps");
        Add(FolioCategory.PdfPrint, "Docs", "#E11D48", "Print / DjVu Spec", FolioFormatTier.BinaryRecovery, FolioStudioKind.Recovery, false,
            "djvu", "ps", "eps");

        // Category 2: Word Processing & Rich Documents (27)
        Add(FolioCategory.DocsWriter, "Docs", "#3B82F6", "Word Document", FolioFormatTier.NativeCrud, FolioStudioKind.Docs, true,
            "docx", "docm", "dotx", "dotm");
        Add(FolioCategory.DocsWriter, "Docs", "#2563EB", "OpenDocument Text", FolioFormatTier.NativeCrud, FolioStudioKind.Docs, true,
            "odt", "ott", "fodt");
        Add(FolioCategory.DocsWriter, "Docs", "#60A5FA", "Rich Text / AbiWord", FolioFormatTier.NativeCrud, FolioStudioKind.Docs, true,
            "rtf", "abw", "zabw");
        Add(FolioCategory.DocsWriter, "Docs", "#38BDF8", "Structured Legacy Doc", FolioFormatTier.StructuredConvert, FolioStudioKind.Docs, false,
            "doc", "dot", "hwpx", "kwd", "sxw", "stw", "uot");
        Add(FolioCategory.DocsWriter, "Docs", "#0284C7", "Legacy / Proprietary Doc", FolioFormatTier.BinaryRecovery, FolioStudioKind.Recovery, false,
            "pages", "hwp", "wpd", "wps", "wri", "lwp", "sdw", "mcw", "mwd", "cwk");

        // Category 3: Spreadsheets & Tabular Data (31)
        Add(FolioCategory.SheetsData, "Sheets", "#10B981", "Excel Workbook", FolioFormatTier.NativeCrud, FolioStudioKind.Sheets, true,
            "xlsx", "xlsm", "xltx", "xltm");
        Add(FolioCategory.SheetsData, "Sheets", "#059669", "OpenDocument Sheet", FolioFormatTier.NativeCrud, FolioStudioKind.Sheets, true,
            "ods", "ots", "fods");
        Add(FolioCategory.SheetsData, "Sheets", "#34D399", "Tabular Data Sheet", FolioFormatTier.NativeCrud, FolioStudioKind.Sheets, true,
            "csv", "tsv", "dif", "sylk", "slk", "gnumeric");
        Add(FolioCategory.SheetsData, "Sheets", "#14B8A6", "Structured Legacy Sheet", FolioFormatTier.StructuredConvert, FolioStudioKind.Sheets, false,
            "xls", "xlt", "ksp", "sxc", "stc", "uos");
        Add(FolioCategory.SheetsData, "Sheets", "#047857", "Legacy / Binary Sheet", FolioFormatTier.BinaryRecovery, FolioStudioKind.Recovery, false,
            "xlsb", "wk1", "wk3", "wk4", "wks", "123", "numbers", "sdc", "qpw", "wb1", "wb2", "wb3");

        // Category 4: Presentations & Slide Decks (17)
        Add(FolioCategory.SlidesDecks, "Slides", "#F97316", "PowerPoint Deck", FolioFormatTier.NativeCrud, FolioStudioKind.Slides, true,
            "pptx", "pptm", "potx", "potm", "ppsx", "ppsm");
        Add(FolioCategory.SlidesDecks, "Slides", "#EA580C", "OpenDocument Deck", FolioFormatTier.NativeCrud, FolioStudioKind.Slides, true,
            "odp", "otp", "fodp");
        Add(FolioCategory.SlidesDecks, "Slides", "#FB923C", "Structured Legacy Deck", FolioFormatTier.StructuredConvert, FolioStudioKind.Slides, false,
            "ppt", "pot", "pps", "sxi", "sti", "uop");
        Add(FolioCategory.SlidesDecks, "Slides", "#D97706", "Legacy / Keynote Deck", FolioFormatTier.BinaryRecovery, FolioStudioKind.Recovery, false,
            "key", "sdd");

        // Category 5: Plain Text, Technical Markup, Web & Publishing XML (29 + dev text)
        Add(FolioCategory.MarkupWeb, "Latex", "#06B6D4", "LaTeX / BibTeX", FolioFormatTier.NativeCrud, FolioStudioKind.Latex, true,
            "tex", "latex", "bib");
        Add(FolioCategory.MarkupWeb, "Text", "#0EA5E9", "Web / MHTML Document", FolioFormatTier.NativeCrud, FolioStudioKind.Jot, true,
            "html", "htm", "xhtml", "mhtml", "mht");
        Add(FolioCategory.MarkupWeb, "Text", "#8B5CF6", "Markdown & Markup", FolioFormatTier.NativeCrud, FolioStudioKind.Jot, true,
            "txt", "md", "markdown", "xml", "xsl", "xslt", "rst", "adoc", "asciidoc",
            "org", "wiki", "mediawiki", "textile", "pod", "man", "roff", "troff", "groff",
            "docbook", "dita", "json", "log", "cs", "dart", "ps1");
        Add(FolioCategory.MarkupWeb, "Text", "#7C3AED", "SGML Document", FolioFormatTier.StructuredConvert, FolioStudioKind.Jot, true,
            "sgml");

        // Category 6: E-Books & Comic Archives (20)
        Add(FolioCategory.BooksComics, "Books", "#EC4899", "E-Book", FolioFormatTier.NativeCrud, FolioStudioKind.Shelf, true,
            "epub", "fb2");
        Add(FolioCategory.BooksComics, "Books", "#D946EF", "Comic Archive", FolioFormatTier.NativeCrud, FolioStudioKind.Comic, true,
            "cbz", "cbt");
        Add(FolioCategory.BooksComics, "Books", "#C026D3", "Structured Comic", FolioFormatTier.StructuredConvert, FolioStudioKind.Comic, false,
            "cbr", "cb7", "cba");
        Add(FolioCategory.BooksComics, "Books", "#A855F7", "Palm / Kindle E-Book", FolioFormatTier.StructuredConvert, FolioStudioKind.Shelf, false,
            "mobi", "azw", "azw3", "azw4", "pdb", "prc", "tcr");
        Add(FolioCategory.BooksComics, "Books", "#9333EA", "DRM / Legacy E-Book", FolioFormatTier.BinaryRecovery, FolioStudioKind.Recovery, false,
            "kfx", "lit", "lrf", "lrx", "rb", "snb");

        // Category 7: Desktop Publishing, Screenwriting & Knowledge Notes (12)
        Add(FolioCategory.ScriptNotes, "Docs", "#2DD4BF", "Screenplay / Notes", FolioFormatTier.NativeCrud, FolioStudioKind.Docs, true,
            "fdx", "fountain", "enex");
        Add(FolioCategory.ScriptNotes, "Docs", "#0D9488", "Structured Script / Story", FolioFormatTier.StructuredConvert, FolioStudioKind.Docs, false,
            "celtx", "idml", "scriv");
        Add(FolioCategory.ScriptNotes, "Docs", "#0F766E", "DTP / OneNote Binary", FolioFormatTier.BinaryRecovery, FolioStudioKind.Recovery, false,
            "pub", "indd", "qxp", "pmd", "one", "onepkg");

        // Category 8: Mail, Contacts & Calendar / PIM (6)
        Add(FolioCategory.MailPim, "Mail", "#F43F5E", "Mail / PIM", FolioFormatTier.NativeCrud, FolioStudioKind.MailPim, true,
            "eml", "mbox", "vcf", "ics");
        Add(FolioCategory.MailPim, "Mail", "#E11D48", "Outlook Mail", FolioFormatTier.StructuredConvert, FolioStudioKind.MailPim, false,
            "msg", "oft");

        // Category 9: Vector Graphics, Diagrams & CAD (14)
        Add(FolioCategory.VectorCad, "Vector", "#14B8A6", "Vector / CAD", FolioFormatTier.NativeCrud, FolioStudioKind.VectorCad, true,
            "svg", "dxf", "odg");
        Add(FolioCategory.VectorCad, "Vector", "#0D9488", "Diagram / Metafile / AI", FolioFormatTier.StructuredConvert, FolioStudioKind.VectorCad, false,
            "vsdx", "vsdm", "plt", "wmf", "emf", "ai");
        Add(FolioCategory.VectorCad, "Vector", "#115E59", "Binary CAD / Vector", FolioFormatTier.BinaryRecovery, FolioStudioKind.Recovery, false,
            "dwg", "vsd", "cgm", "xar", "cdr");

        // Archive
        Add(FolioCategory.Archive, "Other", "#6366F1", "ZIP Archive", FolioFormatTier.NativeCrud, FolioStudioKind.Archive, true,
            "zip");

        return map;
    }

    internal static string NormalizeExtension(string pathOrExt)
    {
        if (string.IsNullOrWhiteSpace(pathOrExt)) return "";
        var trimmed = pathOrExt.Trim();
        var lower = trimmed.ToLowerInvariant();
        if (lower.StartsWith("pdf/", StringComparison.Ordinal))
            return lower.Replace("/", "", StringComparison.Ordinal);

        var dotIdx = lower.LastIndexOf('.');
        if (dotIdx >= 0 && dotIdx < lower.Length - 1)
            return lower[(dotIdx + 1)..];

        return lower.StartsWith('.') ? lower[1..] : lower;
    }

    internal static bool TryGet(string pathOrExt, out FolioFormatInfo spec)
    {
        var ext = NormalizeExtension(pathOrExt);
        if (ext.Length > 0 && _specs.TryGetValue(ext, out var found))
        {
            spec = found;
            return true;
        }
        spec = _fallback;
        return false;
    }

    internal static FolioFormatInfo GetOrFallback(string pathOrExt)
    {
        var ext = NormalizeExtension(pathOrExt);
        if (ext.Length > 0 && _specs.TryGetValue(ext, out var found))
            return found;

        return string.IsNullOrEmpty(ext)
            ? _fallback
            : _fallback with { Extension = ext, Badge = ext.ToUpperInvariant() };
    }

    internal static bool IsRecognized(string pathOrExt) => TryGet(pathOrExt, out _);

    internal static bool LooksLikePdf(ReadOnlySpan<byte> header) =>
        header.Length >= 5 &&
        header[0] == 0x25 && header[1] == 0x50 && header[2] == 0x44 && header[3] == 0x46 && header[4] == 0x2D; // %PDF-

    internal static bool LooksLikeZip(ReadOnlySpan<byte> header) =>
        header.Length >= 4 &&
        header[0] == 0x50 && header[1] == 0x4B && header[2] == 0x03 && header[3] == 0x04;

    internal static bool LooksLikeOle2(ReadOnlySpan<byte> header) =>
        header.Length >= 8 &&
        header[0] == 0xD0 && header[1] == 0xCF && header[2] == 0x11 && header[3] == 0xE0 &&
        header[4] == 0xA1 && header[5] == 0xB1 && header[6] == 0x1A && header[7] == 0xE1;

    internal static bool LooksLikeGzip(ReadOnlySpan<byte> header) =>
        header.Length >= 2 && header[0] == 0x1F && header[1] == 0x8B;
}
