using System.Globalization;
using System.IO.Compression;
using System.Xml;
using System.Xml.Linq;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

internal enum SlideLayoutKind
{
    TitleSlide,
    TitleAndBullets,
    TwoColumn,
    SectionHeader,
    EquationShowcase,
}

internal enum DeckThemeKind
{
    ObsidianExecutive,
    EditorialLight,
    CobaltGradient,
    EmeraldMinimal,
}

internal sealed record SlideBackground(
    string? SolidHex,
    string? GradientEndHex = null,
    double GradientAngleDeg = 135,
    byte[]? ImageBytes = null,
    string? ImageExt = null);

internal sealed record SlideTextRun(
    string Text,
    double FontSizePt,
    bool Bold,
    bool Italic,
    string? ColorHex);

internal sealed record SlideParagraph(
    IReadOnlyList<SlideTextRun> Runs,
    string Alignment = "l",
    string BulletPrefix = "",
    int IndentLevel = 0);

internal abstract record SlideVisualElement(double X, double Y, double W, double H);

internal sealed record SlideShapeElement(
    double X,
    double Y,
    double W,
    double H,
    string Geometry,
    string? FillHex,
    string? StrokeHex,
    double StrokePt) : SlideVisualElement(X, Y, W, H);

internal sealed record SlideTextElement(
    double X,
    double Y,
    double W,
    double H,
    string? FillHex,
    string? StrokeHex,
    IReadOnlyList<SlideParagraph> Paragraphs,
    string? PlaceholderType = null) : SlideVisualElement(X, Y, W, H);

internal sealed record SlideImageElement(
    double X,
    double Y,
    double W,
    double H,
    byte[] ImageBytes,
    string FileName,
    string AltText = "") : SlideVisualElement(X, Y, W, H);

internal sealed record SlideTableElement(
    double X,
    double Y,
    double W,
    double H,
    IReadOnlyList<IReadOnlyList<string>> Rows,
    bool HasHeaderRow = true) : SlideVisualElement(X, Y, W, H);

internal sealed class PresentationSlide
{
    internal string Title { get; set; }
    internal string Body { get; set; }
    internal string RightColumn { get; set; }
    internal string Notes { get; set; }
    internal SlideLayoutKind Layout { get; set; }
    internal SlideBackground? Background { get; set; }
    internal List<SlideVisualElement> VisualElements { get; }

    internal bool HasRichVisuals =>
        VisualElements.Count > 0 ||
        Background?.ImageBytes is not null ||
        Background?.SolidHex is not null;

    internal int ImageCount => VisualElements.OfType<SlideImageElement>().Count();
    internal int TableCount => VisualElements.OfType<SlideTableElement>().Count();

    internal PresentationSlide(
        string title,
        string body,
        string rightColumn = "",
        string notes = "",
        SlideLayoutKind layout = SlideLayoutKind.TitleAndBullets,
        SlideBackground? background = null,
        IEnumerable<SlideVisualElement>? visualElements = null)
    {
        Title = title;
        Body = body;
        RightColumn = rightColumn;
        Notes = notes;
        Layout = layout;
        Background = background;
        VisualElements = visualElements is not null ? [.. visualElements] : [];
    }

    internal PresentationSlide Clone() =>
        new(Title, Body, RightColumn, Notes, Layout, Background, VisualElements);
}

internal sealed record PresentationDeckSnapshot(
    DeckThemeKind Theme,
    int ActiveSlideIndex,
    List<PresentationSlide> Slides,
    long SlideWidthEmu = 12192000,
    long SlideHeightEmu = 6858000);

internal sealed class PresentationDeck
{
    internal string FileName { get; set; }
    internal DeckThemeKind Theme { get; set; }
    internal List<PresentationSlide> Slides { get; }
    internal long SlideWidthEmu { get; set; } = 12192000;
    internal long SlideHeightEmu { get; set; } = 6858000;

    internal double AspectRatio => SlideHeightEmu > 0 && SlideWidthEmu > 0
        ? Math.Clamp((double)SlideHeightEmu / SlideWidthEmu, 0.4, 1.2)
        : 9.0 / 16.0;

    internal PresentationDeck(string fileName, DeckThemeKind theme, List<PresentationSlide> slides,
        long slideWidthEmu = 12192000, long slideHeightEmu = 6858000)
    {
        FileName = fileName;
        Theme = theme;
        Slides = slides;
        SlideWidthEmu = slideWidthEmu > 0 ? slideWidthEmu : 12192000;
        SlideHeightEmu = slideHeightEmu > 0 ? slideHeightEmu : 6858000;
    }

    internal PresentationDeckSnapshot CaptureSnapshot(int activeSlideIndex) =>
        new(Theme, activeSlideIndex, Slides.Select(s => s.Clone()).ToList(), SlideWidthEmu, SlideHeightEmu);

    internal int RestoreSnapshot(PresentationDeckSnapshot snap)
    {
        Theme = snap.Theme;
        SlideWidthEmu = snap.SlideWidthEmu > 0 ? snap.SlideWidthEmu : 12192000;
        SlideHeightEmu = snap.SlideHeightEmu > 0 ? snap.SlideHeightEmu : 6858000;
        Slides.Clear();
        foreach (var s in snap.Slides) Slides.Add(s.Clone());
        if (Slides.Count == 0) Slides.Add(new PresentationSlide("Slide 1", ""));
        return Math.Clamp(snap.ActiveSlideIndex, 0, Slides.Count - 1);
    }

    internal static PresentationDeck CreateEmpty(string fileName = "Untitled.pptx") =>
        new(fileName, DeckThemeKind.ObsidianExecutive,
        [
            new("", "", notes: "", layout: SlideLayoutKind.TitleSlide),
        ]);

    internal static PresentationDeck CreateBlank(string fileName = "Untitled.pptx") =>
        new(fileName, DeckThemeKind.ObsidianExecutive,
        [
            new("Makaw Presentation", "Native 16:9 Slide Deck with Equations & Speaker Notes\nPrepared in Makaw Slides Studio",
                notes: "Welcome attendees and introduce the core goals.", layout: SlideLayoutKind.TitleSlide),
            new("Key Takeaways", "• Zero-latency native presentation workflow\n• Supports inline LaTeX: $E = mc^2$ and $\\alpha + \\beta = \\gamma$\n• Instant full-screen Present Mode (F5) & PDF deck export",
                notes: "Highlight live equation rendering and PDF export.", layout: SlideLayoutKind.TitleAndBullets),
            new("Quantitative Comparison", "Native WinUI 3\n• Fast cold start\n• Full offline OOXML\n• Hardware-accelerated UI",
                "Cloud Alternatives\n• Browser tab overhead\n• Network latency\n• Limited local privacy",
                notes: "Walk through left vs right column metrics.", layout: SlideLayoutKind.TwoColumn),
        ]);
}

/// <summary>
/// Full-fidelity bounded OOXML (.pptx) reader extracting 16:9/4:3/custom dimensions,
/// theme color palettes, master/layout backgrounds &amp; placeholders, nested group transforms,
/// embedded images, tables, shapes, styled text runs, bullets, and speaker notes.
/// </summary>
internal static class PptxDeckReader
{
    private const int MaxEntryBytes = 16 * 1024 * 1024;
    private const int MaxImageBytes = 8 * 1024 * 1024;
    private const long MaxDeckImageBytes = 64 * 1024 * 1024;
    private const int MaxSlides = 200;

    private static readonly XNamespace P = "http://schemas.openxmlformats.org/presentationml/2006/main";
    private static readonly XNamespace A = "http://schemas.openxmlformats.org/drawingml/2006/main";
    private static readonly XNamespace R = "http://schemas.openxmlformats.org/officeDocument/2006/relationships";
    private static readonly XNamespace PkgRel = "http://schemas.openxmlformats.org/package/2006/relationships";

    private sealed record RectEmu(double X, double Y, double W, double H);
    private sealed record TransformBox(RectEmu WorldRect, RectEmu ChildRect);
    private sealed record LayoutCacheEntry(
        XDocument Doc,
        Dictionary<string, string> Rels,
        string BaseDir,
        string? MasterPath);

    internal static PresentationDeck Read(string fileName, Stream source, CancellationToken token = default)
    {
        token.ThrowIfCancellationRequested();
        if (FileExclusionFilter.ShouldExclude(fileName))
            throw new ReaderException("This file is excluded by Makaw’s privacy rules.");

        try
        {
            using var archive = new ZipArchive(source, ZipArchiveMode.Read, leaveOpen: true);
            var presEntry = archive.GetEntry("ppt/presentation.xml")
                ?? throw new ReaderException("Presentation metadata missing in this PPTX file.");
            var presDoc = ReadXml(presEntry, token);

            var sldSz = presDoc.Root?.Element(P + "sldSz");
            var slideW = TryParseLong(sldSz?.Attribute("cx")?.Value) ?? 12192000L;
            var slideH = TryParseLong(sldSz?.Attribute("cy")?.Value) ?? 6858000L;
            if (slideW <= 0) slideW = 12192000L;
            if (slideH <= 0) slideH = 6858000L;

            var colorMap = ReadThemeColors(archive, token);
            var layoutCache = new Dictionary<string, LayoutCacheEntry>(StringComparer.OrdinalIgnoreCase);
            var mediaCache = new Dictionary<string, byte[]>(StringComparer.OrdinalIgnoreCase);
            long totalMediaBytes = 0;

            var rels = ReadRels(FindEntry(archive, "ppt/_rels/presentation.xml.rels"), token);
            var slideTargets = new List<string>();
            foreach (var sldId in presDoc.Descendants(P + "sldId").Take(MaxSlides))
            {
                var rid = sldId.Attribute(R + "id")?.Value;
                if (!string.IsNullOrEmpty(rid) && rels.TryGetValue(rid, out var target))
                {
                    slideTargets.Add(NormalizeZipPath("ppt", target));
                }
            }

            if (slideTargets.Count == 0)
            {
                slideTargets.AddRange(archive.Entries
                    .Where(e => e.FullName.StartsWith("ppt/slides/slide", StringComparison.OrdinalIgnoreCase) &&
                                e.FullName.EndsWith(".xml", StringComparison.OrdinalIgnoreCase))
                    .OrderBy(e => e.FullName, StringComparer.OrdinalIgnoreCase)
                    .Take(MaxSlides)
                    .Select(e => e.FullName));
            }

            byte[]? LoadMediaBytes(string zipPath)
            {
                if (mediaCache.TryGetValue(zipPath, out var cached)) return cached;
                var entry = FindEntry(archive, zipPath);
                if (entry is null || entry.Length <= 0 || entry.Length > MaxImageBytes) return null;
                if (totalMediaBytes + entry.Length > MaxDeckImageBytes) return null;
                var ext = Path.GetExtension(zipPath).ToLowerInvariant();
                if (ext is not (".png" or ".jpg" or ".jpeg" or ".gif" or ".bmp" or ".webp")) return null;
                var bytes = ReadBoundedBytes(entry, MaxImageBytes, token);
                totalMediaBytes += bytes.Length;
                mediaCache[zipPath] = bytes;
                return bytes;
            }

            LayoutCacheEntry? GetPartEntry(string partPath)
            {
                if (layoutCache.TryGetValue(partPath, out var cached)) return cached;
                var entry = FindEntry(archive, partPath);
                if (entry is null) return null;
                var doc = ReadXml(entry, token);
                var baseDir = GetZipDir(partPath);
                var relsPath = $"{baseDir}/_rels/{Path.GetFileName(partPath)}.rels";
                var partRels = ReadRels(FindEntry(archive, relsPath), token);
                var masterTarget = partRels.Values.FirstOrDefault(v =>
                    v.Contains("slideMaster", StringComparison.OrdinalIgnoreCase));
                var masterPath = masterTarget is not null ? NormalizeZipPath(baseDir, masterTarget) : null;
                var item = new LayoutCacheEntry(doc, partRels, baseDir, masterPath);
                layoutCache[partPath] = item;
                return item;
            }

            var slides = new List<PresentationSlide>();
            foreach (var slidePath in slideTargets)
            {
                token.ThrowIfCancellationRequested();
                var slideEntry = FindEntry(archive, slidePath);
                if (slideEntry is null) continue;

                var slideDoc = ReadXml(slideEntry, token);
                var slideDir = GetZipDir(slidePath);
                var relPath = $"{slideDir}/_rels/{Path.GetFileName(slidePath)}.rels";
                var slideRels = ReadRels(FindEntry(archive, relPath), token);

                var layoutTarget = slideRels.Values.FirstOrDefault(v =>
                    v.Contains("slideLayout", StringComparison.OrdinalIgnoreCase));
                var layoutPath = layoutTarget is not null ? NormalizeZipPath(slideDir, layoutTarget) : null;
                var layoutEntry = layoutPath is not null ? GetPartEntry(layoutPath) : null;
                var masterEntry = layoutEntry?.MasterPath is not null ? GetPartEntry(layoutEntry.MasterPath) : null;

                // Resolve background: Slide -> SlideLayout -> SlideMaster
                var bg = ExtractBackground(slideDoc.Root?.Element(P + "cSld"), slideRels, slideDir, colorMap, LoadMediaBytes)
                         ?? (layoutEntry is not null
                             ? ExtractBackground(layoutEntry.Doc.Root?.Element(P + "cSld"), layoutEntry.Rels, layoutEntry.BaseDir, colorMap, LoadMediaBytes)
                             : null)
                         ?? (masterEntry is not null
                             ? ExtractBackground(masterEntry.Doc.Root?.Element(P + "cSld"), masterEntry.Rels, masterEntry.BaseDir, colorMap, LoadMediaBytes)
                             : null);

                var visualElements = new List<SlideVisualElement>();

                // Decorative background images / brand bars from Master & Layout (non-placeholder shapes only)
                if (masterEntry?.Doc.Root?.Element(P + "cSld")?.Element(P + "spTree") is { } masterTree)
                {
                    CollectDecorativeMasterOrLayoutElements(masterTree, masterEntry.Rels, masterEntry.BaseDir,
                        slideW, slideH, colorMap, LoadMediaBytes, visualElements, token);
                }
                if (layoutEntry?.Doc.Root?.Element(P + "cSld")?.Element(P + "spTree") is { } layoutTree)
                {
                    CollectDecorativeMasterOrLayoutElements(layoutTree, layoutEntry.Rels, layoutEntry.BaseDir,
                        slideW, slideH, colorMap, LoadMediaBytes, visualElements, token);
                }

                // Build placeholder lookup across Layout + Master so shapes with empty <p:spPr/> inherit coordinates!
                RectEmu? ResolvePlaceholderRect(string? phType, string? phIdx)
                {
                    return FindPlaceholderRect(layoutEntry?.Doc, phType, phIdx)
                           ?? FindPlaceholderRect(masterEntry?.Doc, phType, phIdx);
                }

                var extractedTexts = new List<(string? PhType, string Text, double TopY, double LeftX)>();
                var slideTree = slideDoc.Root?.Element(P + "cSld")?.Element(P + "spTree");
                if (slideTree is not null)
                {
                    var rootFrame = new RectEmu(0, 0, slideW, slideH);
                    WalkShapeTree(slideTree, new TransformBox(rootFrame, rootFrame), slideW, slideH,
                        slideRels, slideDir, colorMap, LoadMediaBytes, ResolvePlaceholderRect,
                        visualElements, extractedTexts, depth: 0, token: token);
                }

                // Derive Title, Body, RightColumn for filmstrip, sorter grid, find, and quick editing
                var titleItem = extractedTexts.FirstOrDefault(t =>
                    t.PhType is "title" or "ctrTitle");
                if (string.IsNullOrEmpty(titleItem.Text) && extractedTexts.Count > 0)
                {
                    titleItem = extractedTexts.OrderBy(t => t.TopY).First();
                }

                var title = !string.IsNullOrWhiteSpace(titleItem.Text)
                    ? titleItem.Text.Replace('\n', ' ').Trim()
                    : $"Slide {slides.Count + 1}";

                var remaining = extractedTexts
                    .Where(t => !(t.PhType == titleItem.PhType && t.Text == titleItem.Text && Math.Abs(t.TopY - titleItem.TopY) < 0.001))
                    .OrderBy(t => t.TopY)
                    .ThenBy(t => t.LeftX)
                    .ToList();

                var imgCount = visualElements.OfType<SlideImageElement>().Count();
                var tblCount = visualElements.OfType<SlideTableElement>().Count();

                string body;
                string rightCol = "";
                if (remaining.Count > 0)
                {
                    var leftItems = remaining.Where(r => r.LeftX < 0.48 || remaining.Count == 1).Select(r => r.Text).ToList();
                    var rightItems = remaining.Count > 1 ? remaining.Where(r => r.LeftX >= 0.48).Select(r => r.Text).ToList() : [];
                    if (rightItems.Count > 0 && leftItems.Count > 0)
                    {
                        body = string.Join("\n\n", leftItems);
                        rightCol = string.Join("\n\n", rightItems);
                    }
                    else
                    {
                        body = string.Join("\n\n", remaining.Select(r => r.Text));
                    }
                }
                else
                {
                    var summaryParts = new List<string>();
                    if (imgCount > 0) summaryParts.Add(imgCount == 1 ? "[1 embedded image]" : $"[{imgCount} embedded images]");
                    if (tblCount > 0) summaryParts.Add(tblCount == 1 ? "[1 table]" : $"[{tblCount} tables]");
                    body = string.Join(" · ", summaryParts);
                }

                var notes = "";
                var notesTarget = slideRels.Values.FirstOrDefault(v => v.Contains("notesSlide", StringComparison.OrdinalIgnoreCase));
                if (notesTarget is not null)
                {
                    var notesEntry = FindEntry(archive, NormalizeZipPath(slideDir, notesTarget));
                    if (notesEntry is not null)
                    {
                        var notesDoc = ReadXml(notesEntry, token);
                        var noteLines = notesDoc.Descendants(A + "p")
                            .Select(p => string.Concat(p.Descendants(A + "t").Select(t => t.Value)).Trim())
                            .Where(t => t.Length > 0 && !int.TryParse(t, out _))
                            .ToArray();
                        notes = string.Join("\n", noteLines);
                    }
                }

                var layout = rightCol.Length > 0 ? SlideLayoutKind.TwoColumn
                    : slides.Count == 0 && body.Split('\n').Length <= 3 ? SlideLayoutKind.TitleSlide
                    : SlideLayoutKind.TitleAndBullets;

                slides.Add(new PresentationSlide(title, body, rightCol, notes, layout, bg, visualElements));
            }

            if (slides.Count == 0)
                throw new ReaderException("No readable slides were found in this PPTX presentation.");

            return new PresentationDeck(fileName, DeckThemeKind.ObsidianExecutive, slides, slideW, slideH);
        }
        catch (Exception ex) when (ex is InvalidDataException or XmlException or IOException)
        {
            throw new ReaderException("Makaw couldn’t open this PPTX presentation cleanly. The file may be corrupted or unsupported.");
        }
    }

    private static void WalkShapeTree(
        XElement tree,
        TransformBox parentBox,
        long slideW,
        long slideH,
        Dictionary<string, string> rels,
        string baseDir,
        Dictionary<string, string> colorMap,
        Func<string, byte[]?> loadMedia,
        Func<string?, string?, RectEmu?> resolvePlaceholder,
        List<SlideVisualElement> visuals,
        List<(string? PhType, string Text, double TopY, double LeftX)> extractedTexts,
        int depth,
        CancellationToken token)
    {
        if (depth > 12) return;

        foreach (var child in tree.Elements())
        {
            token.ThrowIfCancellationRequested();

            if (child.Name == P + "grpSp")
            {
                var xfrm = child.Element(P + "grpSpPr")?.Element(A + "xfrm");
                var box = ReadGroupTransform(xfrm, parentBox);
                WalkShapeTree(child, box, slideW, slideH, rels, baseDir, colorMap, loadMedia,
                    resolvePlaceholder, visuals, extractedTexts, depth + 1, token);
                continue;
            }

            if (child.Name == P + "pic")
            {
                var rect = ResolveWorldRect(child.Element(P + "spPr")?.Element(A + "xfrm"), parentBox);
                if (rect is null || rect.W <= 0 || rect.H <= 0) continue;
                var rid = child.Element(P + "blipFill")?.Element(A + "blip")?.Attribute(R + "embed")?.Value;
                if (!string.IsNullOrEmpty(rid) && rels.TryGetValue(rid, out var target))
                {
                    var imgPath = NormalizeZipPath(baseDir, target);
                    var bytes = loadMedia(imgPath);
                    if (bytes is not null)
                    {
                        var alt = child.Element(P + "nvPicPr")?.Element(P + "cNvPr")?.Attribute("descr")?.Value
                                  ?? child.Element(P + "nvPicPr")?.Element(P + "cNvPr")?.Attribute("name")?.Value
                                  ?? Path.GetFileName(imgPath);
                        visuals.Add(new SlideImageElement(
                            rect.X / slideW, rect.Y / slideH, rect.W / slideW, rect.H / slideH,
                            bytes, Path.GetFileName(imgPath), alt));
                    }
                }
                continue;
            }

            if (child.Name == P + "graphicFrame")
            {
                var rect = ResolveWorldRect(child.Element(P + "xfrm"), parentBox);
                var tbl = child.Descendants(A + "tbl").FirstOrDefault();
                if (rect is not null && tbl is not null && rect.W > 0 && rect.H > 0)
                {
                    var rows = ExtractTableRows(tbl);
                    if (rows.Count > 0)
                    {
                        visuals.Add(new SlideTableElement(
                            rect.X / slideW, rect.Y / slideH, rect.W / slideW, rect.H / slideH,
                            rows, HasHeaderRow: true));
                        var preview = string.Join("\n", rows.Take(4).Select(r => string.Join(" | ", r)));
                        if (!string.IsNullOrWhiteSpace(preview))
                        {
                            extractedTexts.Add(("tbl", preview, rect.Y / slideH, rect.X / slideW));
                        }
                    }
                }
                continue;
            }

            if (child.Name == P + "sp" || child.Name == P + "cxnSp")
            {
                var nvPr = child.Element(P + "nvSpPr")?.Element(P + "nvPr")
                           ?? child.Element(P + "nvCxnSpPr")?.Element(P + "nvPr");
                var ph = nvPr?.Element(P + "ph");
                var phType = ph?.Attribute("type")?.Value;
                var phIdx = ph?.Attribute("idx")?.Value;

                var spPr = child.Element(P + "spPr");
                var localXfrm = spPr?.Element(A + "xfrm");
                var rect = ResolveWorldRect(localXfrm, parentBox);
                if (rect is null && ph is not null)
                {
                    rect = resolvePlaceholder(phType, phIdx);
                }

                var txBody = child.Element(P + "txBody");
                var paragraphs = txBody is not null ? ExtractParagraphs(txBody, colorMap, phType) : [];
                var plain = string.Join("\n", paragraphs
                    .Select(p => (p.BulletPrefix + string.Concat(p.Runs.Select(r => r.Text))).Trim())
                    .Where(s => s.Length > 0));

                // Skip empty footer/date/slide-number boilerplate shapes
                if (phType is "sldNum" or "dt" or "ftr" && plain.Length <= 8 && rect is null) continue;

                if (rect is not null && rect.W > 0 && rect.H > 0)
                {
                    var nx = rect.X / slideW;
                    var ny = rect.Y / slideH;
                    var nw = rect.W / slideW;
                    var nh = rect.H / slideH;

                    var fillHex = ResolveFillHex(spPr, colorMap);
                    var (strokeHex, strokePt) = ResolveStroke(spPr, colorMap);
                    var geom = spPr?.Element(A + "prstGeom")?.Attribute("prst")?.Value ?? "rect";

                    if (paragraphs.Count > 0 && !string.IsNullOrWhiteSpace(plain))
                    {
                        visuals.Add(new SlideTextElement(nx, ny, nw, nh, fillHex, strokeHex, paragraphs, phType));
                    }
                    else if (fillHex is not null || strokeHex is not null)
                    {
                        visuals.Add(new SlideShapeElement(nx, ny, nw, nh, geom, fillHex, strokeHex, strokePt));
                    }
                }

                if (!string.IsNullOrWhiteSpace(plain) && phType is not ("sldNum" or "dt" or "ftr"))
                {
                    var normTop = rect is not null ? rect.Y / slideH : 0.25 + extractedTexts.Count * 0.12;
                    var normLeft = rect is not null ? rect.X / slideW : 0.08;
                    extractedTexts.Add((phType, plain, normTop, normLeft));
                }
            }
        }
    }

    private static void CollectDecorativeMasterOrLayoutElements(
        XElement tree,
        Dictionary<string, string> rels,
        string baseDir,
        long slideW,
        long slideH,
        Dictionary<string, string> colorMap,
        Func<string, byte[]?> loadMedia,
        List<SlideVisualElement> visuals,
        CancellationToken token)
    {
        var rootFrame = new RectEmu(0, 0, slideW, slideH);
        foreach (var child in tree.Elements())
        {
            token.ThrowIfCancellationRequested();
            if (child.Name == P + "pic")
            {
                var isPh = child.Element(P + "nvPicPr")?.Element(P + "nvPr")?.Element(P + "ph") is not null;
                if (isPh) continue;
                var rect = ResolveWorldRect(child.Element(P + "spPr")?.Element(A + "xfrm"), new TransformBox(rootFrame, rootFrame));
                if (rect is null || rect.W <= 0 || rect.H <= 0) continue;
                var rid = child.Element(P + "blipFill")?.Element(A + "blip")?.Attribute(R + "embed")?.Value;
                if (!string.IsNullOrEmpty(rid) && rels.TryGetValue(rid, out var target))
                {
                    var imgPath = NormalizeZipPath(baseDir, target);
                    var bytes = loadMedia(imgPath);
                    if (bytes is not null)
                    {
                        visuals.Add(new SlideImageElement(
                            rect.X / slideW, rect.Y / slideH, rect.W / slideW, rect.H / slideH,
                            bytes, Path.GetFileName(imgPath), "Slide master/layout graphic"));
                    }
                }
            }
            else if (child.Name == P + "sp")
            {
                if (child.Element(P + "nvSpPr")?.Element(P + "nvPr")?.Element(P + "ph") is not null) continue;
                var spPr = child.Element(P + "spPr");
                var rect = ResolveWorldRect(spPr?.Element(A + "xfrm"), new TransformBox(rootFrame, rootFrame));
                if (rect is null || rect.W <= 0 || rect.H <= 0) continue;
                var fillHex = ResolveFillHex(spPr, colorMap);
                var (strokeHex, strokePt) = ResolveStroke(spPr, colorMap);
                var geom = spPr?.Element(A + "prstGeom")?.Attribute("prst")?.Value ?? "rect";
                if (fillHex is not null || strokeHex is not null)
                {
                    visuals.Add(new SlideShapeElement(
                        rect.X / slideW, rect.Y / slideH, rect.W / slideW, rect.H / slideH,
                        geom, fillHex, strokeHex, strokePt));
                }
            }
        }
    }

    private static RectEmu? FindPlaceholderRect(XDocument? doc, string? phType, string? phIdx)
    {
        if (doc?.Root is null) return null;
        XElement? match = null;
        foreach (var sp in doc.Descendants(P + "sp"))
        {
            var ph = sp.Element(P + "nvSpPr")?.Element(P + "nvPr")?.Element(P + "ph");
            if (ph is null) continue;
            var t = ph.Attribute("type")?.Value;
            var i = ph.Attribute("idx")?.Value;
            if (!string.IsNullOrEmpty(phIdx) && i == phIdx && (string.IsNullOrEmpty(phType) || t == phType))
            {
                match = sp;
                break;
            }
            if (!string.IsNullOrEmpty(phType) && t == phType && match is null)
            {
                match = sp;
            }
        }
        var xfrm = match?.Element(P + "spPr")?.Element(A + "xfrm");
        return ReadRawRect(xfrm);
    }

    private static SlideBackground? ExtractBackground(
        XElement? cSld,
        Dictionary<string, string> rels,
        string baseDir,
        Dictionary<string, string> colorMap,
        Func<string, byte[]?> loadMedia)
    {
        var bg = cSld?.Element(P + "bg");
        if (bg is null) return null;

        var bgPr = bg.Element(P + "bgPr");
        if (bgPr is not null)
        {
            var blip = bgPr.Element(A + "blipFill")?.Element(A + "blip")?.Attribute(R + "embed")?.Value;
            if (!string.IsNullOrEmpty(blip) && rels.TryGetValue(blip, out var target))
            {
                var path = NormalizeZipPath(baseDir, target);
                var bytes = loadMedia(path);
                if (bytes is not null) return new SlideBackground(null, ImageBytes: bytes, ImageExt: Path.GetExtension(path));
            }

            var solid = ResolveColorElement(bgPr.Element(A + "solidFill"), colorMap);
            if (solid is not null) return new SlideBackground(solid);

            var grad = bgPr.Element(A + "gradFill")?.Element(A + "gsLst");
            if (grad is not null)
            {
                var stops = grad.Elements(A + "gs").ToArray();
                if (stops.Length > 0)
                {
                    var c1 = ResolveColorElement(stops[0], colorMap);
                    var c2 = ResolveColorElement(stops[^1], colorMap);
                    if (c1 is not null) return new SlideBackground(c1, c2);
                }
            }
        }

        var bgRef = bg.Element(P + "bgRef");
        if (bgRef is not null)
        {
            var hex = ResolveColorElement(bgRef, colorMap);
            if (hex is not null) return new SlideBackground(hex);
        }

        return null;
    }

    private static List<IReadOnlyList<string>> ExtractTableRows(XElement tbl)
    {
        var rows = new List<IReadOnlyList<string>>();
        foreach (var tr in tbl.Elements(A + "tr").Take(80))
        {
            var cells = new List<string>();
            foreach (var tc in tr.Elements(A + "tc").Take(24))
            {
                var paras = tc.Descendants(A + "p")
                    .Select(p => string.Concat(p.Descendants(A + "t").Select(t => t.Value)).Trim())
                    .Where(s => s.Length > 0);
                cells.Add(string.Join("\n", paras));
            }
            if (cells.Count > 0) rows.Add(cells);
        }
        return rows;
    }

    private static List<SlideParagraph> ExtractParagraphs(XElement txBody, Dictionary<string, string> colorMap, string? phType)
    {
        var defaultPt = phType is "title" or "ctrTitle" ? 28.0 : phType == "subTitle" ? 18.0 : 14.0;
        var defaultBold = phType is "title" or "ctrTitle";
        var list = new List<SlideParagraph>();

        var autoNum = 1;
        foreach (var p in txBody.Elements(A + "p"))
        {
            var pPr = p.Element(A + "pPr");
            var algn = pPr?.Attribute("algn")?.Value ?? (phType is "ctrTitle" or "subTitle" ? "ctr" : "l");
            var lvl = int.TryParse(pPr?.Attribute("lvl")?.Value, out var lVal) ? Math.Clamp(lVal, 0, 5) : 0;

            var bulletPrefix = "";
            if (pPr?.Element(A + "buNone") is null)
            {
                var buChar = pPr?.Element(A + "buChar")?.Attribute("char")?.Value;
                if (!string.IsNullOrEmpty(buChar))
                {
                    bulletPrefix = buChar == "•" ? "• " : $"{buChar} ";
                }
                else if (pPr?.Element(A + "buAutoNum") is not null)
                {
                    bulletPrefix = $"{autoNum++}. ";
                }
            }

            var runs = new List<SlideTextRun>();
            foreach (var child in p.Elements())
            {
                if (child.Name == A + "r")
                {
                    var text = child.Element(A + "t")?.Value ?? "";
                    if (text.Length == 0) continue;
                    var rPr = child.Element(A + "rPr");
                    var sz = int.TryParse(rPr?.Attribute("sz")?.Value, out var szH) && szH > 0 ? szH / 100.0 : defaultPt;
                    var bold = rPr?.Attribute("b")?.Value is "1" or "true" || (rPr?.Attribute("b") is null && defaultBold);
                    var italic = rPr?.Attribute("i")?.Value is "1" or "true";
                    var colorHex = ResolveColorElement(rPr?.Element(A + "solidFill"), colorMap);
                    runs.Add(new SlideTextRun(text, Math.Clamp(sz, 8, 72), bold, italic, colorHex));
                }
                else if (child.Name == A + "fld")
                {
                    var text = child.Element(A + "t")?.Value ?? "";
                    if (text.Length > 0) runs.Add(new SlideTextRun(text, defaultPt, defaultBold, false, null));
                }
                else if (child.Name == A + "br")
                {
                    runs.Add(new SlideTextRun("\n", defaultPt, false, false, null));
                }
            }

            if (runs.Count > 0)
            {
                list.Add(new SlideParagraph(runs, algn, bulletPrefix, lvl));
            }
        }
        return list;
    }

    private static TransformBox ReadGroupTransform(XElement? xfrm, TransformBox parent)
    {
        var rect = ResolveWorldRect(xfrm, parent) ?? parent.WorldRect;
        var chOff = xfrm?.Element(A + "chOff");
        var chExt = xfrm?.Element(A + "chExt");
        var cx = TryParseDouble(chOff?.Attribute("x")?.Value) ?? 0;
        var cy = TryParseDouble(chOff?.Attribute("y")?.Value) ?? 0;
        var cw = TryParseDouble(chExt?.Attribute("cx")?.Value) ?? rect.W;
        var ch = TryParseDouble(chExt?.Attribute("cy")?.Value) ?? rect.H;
        if (cw <= 0) cw = rect.W;
        if (ch <= 0) ch = rect.H;
        return new TransformBox(rect, new RectEmu(cx, cy, cw, ch));
    }

    private static RectEmu? ResolveWorldRect(XElement? xfrm, TransformBox parent)
    {
        var raw = ReadRawRect(xfrm);
        if (raw is null) return null;
        var sx = parent.ChildRect.W > 0 ? parent.WorldRect.W / parent.ChildRect.W : 1.0;
        var sy = parent.ChildRect.H > 0 ? parent.WorldRect.H / parent.ChildRect.H : 1.0;
        return new RectEmu(
            parent.WorldRect.X + (raw.X - parent.ChildRect.X) * sx,
            parent.WorldRect.Y + (raw.Y - parent.ChildRect.Y) * sy,
            raw.W * sx,
            raw.H * sy);
    }

    private static RectEmu? ReadRawRect(XElement? xfrm)
    {
        if (xfrm is null) return null;
        var off = xfrm.Element(A + "off");
        var ext = xfrm.Element(A + "ext");
        if (off is null || ext is null) return null;
        var x = TryParseDouble(off.Attribute("x")?.Value);
        var y = TryParseDouble(off.Attribute("y")?.Value);
        var w = TryParseDouble(ext.Attribute("cx")?.Value);
        var h = TryParseDouble(ext.Attribute("cy")?.Value);
        if (x is null || y is null || w is null || h is null) return null;
        return new RectEmu(x.Value, y.Value, w.Value, h.Value);
    }

    private static string? ResolveFillHex(XElement? spPr, Dictionary<string, string> colorMap)
    {
        if (spPr is null || spPr.Element(A + "noFill") is not null) return null;
        var solid = ResolveColorElement(spPr.Element(A + "solidFill"), colorMap);
        if (solid is not null) return solid;
        var grad = spPr.Element(A + "gradFill")?.Element(A + "gsLst")?.Elements(A + "gs").FirstOrDefault();
        return ResolveColorElement(grad, colorMap);
    }

    private static (string? Hex, double Pt) ResolveStroke(XElement? spPr, Dictionary<string, string> colorMap)
    {
        var ln = spPr?.Element(A + "ln");
        if (ln is null || ln.Element(A + "noFill") is not null) return (null, 0);
        var hex = ResolveColorElement(ln.Element(A + "solidFill"), colorMap);
        if (hex is null) return (null, 0);
        var w = TryParseDouble(ln.Attribute("w")?.Value) ?? 12700;
        return (hex, Math.Clamp(w / 12700.0, 0.75, 6.0));
    }

    private static Dictionary<string, string> ReadThemeColors(ZipArchive archive, CancellationToken token)
    {
        var map = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase)
        {
            ["dk1"] = "000000", ["lt1"] = "FFFFFF", ["dk2"] = "1F497D", ["lt2"] = "EEECE1",
            ["accent1"] = "4F81BD", ["accent2"] = "C0504D", ["accent3"] = "9BBB59",
            ["accent4"] = "8064A2", ["accent5"] = "4BACC6", ["accent6"] = "F79646",
            ["hlink"] = "0000FF", ["folHlink"] = "800080",
        };
        var entry = archive.Entries.FirstOrDefault(e =>
            e.FullName.StartsWith("ppt/theme/theme", StringComparison.OrdinalIgnoreCase) &&
            e.FullName.EndsWith(".xml", StringComparison.OrdinalIgnoreCase));
        if (entry is not null)
        {
            var doc = ReadXml(entry, token);
            var clrScheme = doc.Descendants(A + "clrScheme").FirstOrDefault();
            if (clrScheme is not null)
            {
                foreach (var el in clrScheme.Elements())
                {
                    var key = el.Name.LocalName;
                    var srgb = el.Element(A + "srgbClr")?.Attribute("val")?.Value;
                    var lastClr = el.Element(A + "sysClr")?.Attribute("lastClr")?.Value;
                    if (IsHex6(srgb)) map[key] = srgb!;
                    else if (IsHex6(lastClr)) map[key] = lastClr!;
                }
            }
        }
        map["tx1"] = map["dk1"];
        map["bg1"] = map["lt1"];
        map["tx2"] = map["dk2"];
        map["bg2"] = map["lt2"];
        return map;
    }

    private static string? ResolveColorElement(XElement? container, Dictionary<string, string> colorMap)
    {
        if (container is null) return null;
        var srgb = container.Element(A + "srgbClr");
        if (srgb is not null)
        {
            var hex = srgb.Attribute("val")?.Value;
            return IsHex6(hex) ? ApplyColorMods(hex!, srgb) : null;
        }
        var scheme = container.Element(A + "schemeClr");
        if (scheme is not null)
        {
            var key = scheme.Attribute("val")?.Value;
            if (!string.IsNullOrEmpty(key) && colorMap.TryGetValue(key, out var hex))
            {
                return ApplyColorMods(hex, scheme);
            }
        }
        return null;
    }

    private static string ApplyColorMods(string hex6, XElement clrNode)
    {
        if (!clrNode.HasElements) return hex6;
        var r = Convert.ToByte(hex6[..2], 16);
        var g = Convert.ToByte(hex6[2..4], 16);
        var b = Convert.ToByte(hex6[4..6], 16);

        if (int.TryParse(clrNode.Element(A + "lumMod")?.Attribute("val")?.Value, out var lumMod))
        {
            var factor = lumMod / 100000.0;
            r = (byte)Math.Clamp(r * factor, 0, 255);
            g = (byte)Math.Clamp(g * factor, 0, 255);
            b = (byte)Math.Clamp(b * factor, 0, 255);
        }
        if (int.TryParse(clrNode.Element(A + "lumOff")?.Attribute("val")?.Value, out var lumOff))
        {
            var add = lumOff / 100000.0 * 255.0;
            r = (byte)Math.Clamp(r + add, 0, 255);
            g = (byte)Math.Clamp(g + add, 0, 255);
            b = (byte)Math.Clamp(b + add, 0, 255);
        }
        if (int.TryParse(clrNode.Element(A + "tint")?.Attribute("val")?.Value, out var tint))
        {
            var f = tint / 100000.0;
            r = (byte)Math.Clamp(255 - (255 - r) * f, 0, 255);
            g = (byte)Math.Clamp(255 - (255 - g) * f, 0, 255);
            b = (byte)Math.Clamp(255 - (255 - b) * f, 0, 255);
        }
        if (int.TryParse(clrNode.Element(A + "shade")?.Attribute("val")?.Value, out var shade))
        {
            var f = shade / 100000.0;
            r = (byte)Math.Clamp(r * f, 0, 255);
            g = (byte)Math.Clamp(g * f, 0, 255);
            b = (byte)Math.Clamp(b * f, 0, 255);
        }
        return $"{r:X2}{g:X2}{b:X2}";
    }

    private static bool IsHex6(string? s) =>
        s is { Length: 6 } && s.All(Uri.IsHexDigit);

    private static long? TryParseLong(string? s) =>
        long.TryParse(s, NumberStyles.Integer, CultureInfo.InvariantCulture, out var v) ? v : null;

    private static double? TryParseDouble(string? s) =>
        double.TryParse(s, NumberStyles.Float, CultureInfo.InvariantCulture, out var v) && double.IsFinite(v) ? v : null;

    private static ZipArchiveEntry? FindEntry(ZipArchive archive, string fullName) =>
        archive.GetEntry(fullName) ?? archive.Entries.FirstOrDefault(e =>
            e.FullName.Equals(fullName, StringComparison.OrdinalIgnoreCase));

    private static string GetZipDir(string zipPath)
    {
        var idx = zipPath.LastIndexOf('/');
        return idx > 0 ? zipPath[..idx] : "";
    }

    private static Dictionary<string, string> ReadRels(ZipArchiveEntry? entry, CancellationToken token)
    {
        var map = new Dictionary<string, string>(StringComparer.Ordinal);
        if (entry is null) return map;
        var doc = ReadXml(entry, token);
        foreach (var rel in doc.Descendants(PkgRel + "Relationship"))
        {
            var id = rel.Attribute("Id")?.Value;
            var target = rel.Attribute("Target")?.Value;
            if (!string.IsNullOrEmpty(id) && !string.IsNullOrEmpty(target)) map[id] = target;
        }
        return map;
    }

    private static string NormalizeZipPath(string baseDir, string relTarget)
    {
        var clean = relTarget.Replace('\\', '/');
        if (clean.StartsWith('/')) return clean.TrimStart('/');
        var parts = baseDir.Split('/', StringSplitOptions.RemoveEmptyEntries).ToList();
        foreach (var seg in clean.Split('/', StringSplitOptions.RemoveEmptyEntries))
        {
            if (seg == ".") continue;
            if (seg == ".." && parts.Count > 0) parts.RemoveAt(parts.Count - 1);
            else if (seg != "..") parts.Add(seg);
        }
        return string.Join('/', parts);
    }

    private static XDocument ReadXml(ZipArchiveEntry entry, CancellationToken token)
    {
        var bytes = ReadBoundedBytes(entry, MaxEntryBytes, token);
        using var ms = new MemoryStream(bytes);
        return XDocument.Load(ms, LoadOptions.None);
    }

    private static byte[] ReadBoundedBytes(ZipArchiveEntry entry, int limit, CancellationToken token)
    {
        if (entry.Length > limit)
            throw new ReaderException($"PPTX entry exceeds {limit / (1024 * 1024)} MB safety limit.");
        using var s = entry.Open();
        using var ms = new MemoryStream();
        var buf = new byte[16 * 1024];
        var total = 0;
        while (true)
        {
            token.ThrowIfCancellationRequested();
            var read = s.Read(buf, 0, buf.Length);
            if (read == 0) break;
            total += read;
            if (total > limit) throw new ReaderException($"PPTX entry exceeds {limit / (1024 * 1024)} MB safety limit.");
            ms.Write(buf, 0, read);
        }
        return ms.ToArray();
    }
}
