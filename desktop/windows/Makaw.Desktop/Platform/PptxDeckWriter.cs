using System.IO.Compression;
using System.Text;
using System.Xml.Linq;

namespace Makaw.Desktop.Platform;

/// <summary>
/// Atomic OOXML (.pptx) writer generating valid 16:9 / custom presentation packages with slides,
/// embedded images (ppt/media/*), structured tables (&lt;a:tbl&gt;), and speaker notes compatible with
/// PowerPoint, Google Slides, and Makaw's PptxDeckReader.
/// </summary>
internal static class PptxDeckWriter
{
    private static readonly XNamespace P = "http://schemas.openxmlformats.org/presentationml/2006/main";
    private static readonly XNamespace A = "http://schemas.openxmlformats.org/drawingml/2006/main";
    private static readonly XNamespace R = "http://schemas.openxmlformats.org/officeDocument/2006/relationships";

    internal static void SavePptx(string path, PresentationDeck deck)
    {
        var slides = deck.Slides.Count > 0 ? deck.Slides : [new PresentationSlide("Slide 1", "")];
        var count = slides.Count;
        var slideW = deck.SlideWidthEmu > 0 ? deck.SlideWidthEmu : 12192000L;
        var slideH = deck.SlideHeightEmu > 0 ? deck.SlideHeightEmu : 6858000L;

        var ctSb = new StringBuilder();
        ctSb.AppendLine(@"<?xml version=""1.0"" encoding=""UTF-8"" standalone=""yes""?>");
        ctSb.AppendLine(@"<Types xmlns=""http://schemas.openxmlformats.org/package/2006/content-types"">");
        ctSb.AppendLine(@"  <Default Extension=""rels"" ContentType=""application/vnd.openxmlformats-package.relationships+xml""/>");
        ctSb.AppendLine(@"  <Default Extension=""xml"" ContentType=""application/xml""/>");
        ctSb.AppendLine(@"  <Default Extension=""png"" ContentType=""image/png""/>");
        ctSb.AppendLine(@"  <Default Extension=""jpg"" ContentType=""image/jpeg""/>");
        ctSb.AppendLine(@"  <Default Extension=""jpeg"" ContentType=""image/jpeg""/>");
        ctSb.AppendLine(@"  <Default Extension=""gif"" ContentType=""image/gif""/>");
        ctSb.AppendLine(@"  <Default Extension=""bmp"" ContentType=""image/bmp""/>");
        ctSb.AppendLine(@"  <Override PartName=""/ppt/presentation.xml"" ContentType=""application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml""/>");
        for (var i = 1; i <= count; i++)
        {
            ctSb.AppendLine($@"  <Override PartName=""/ppt/slides/slide{i}.xml"" ContentType=""application/vnd.openxmlformats-officedocument.presentationml.slide+xml""/>");
            ctSb.AppendLine($@"  <Override PartName=""/ppt/notesSlides/notesSlide{i}.xml"" ContentType=""application/vnd.openxmlformats-officedocument.presentationml.notesSlide+xml""/>");
        }
        ctSb.AppendLine(@"</Types>");

        const string rootRels = @"<?xml version=""1.0"" encoding=""UTF-8"" standalone=""yes""?>
<Relationships xmlns=""http://schemas.openxmlformats.org/package/2006/relationships"">
  <Relationship Id=""rId1"" Type=""http://schemas.openxmlformats.org/officeDocument/2006/relationships/presentation"" Target=""ppt/presentation.xml""/>
</Relationships>";

        var presRelsSb = new StringBuilder();
        presRelsSb.AppendLine(@"<?xml version=""1.0"" encoding=""UTF-8"" standalone=""yes""?>");
        presRelsSb.AppendLine(@"<Relationships xmlns=""http://schemas.openxmlformats.org/package/2006/relationships"">");
        for (var i = 1; i <= count; i++)
        {
            presRelsSb.AppendLine($@"  <Relationship Id=""rId{i}"" Type=""http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide"" Target=""slides/slide{i}.xml""/>");
        }
        presRelsSb.AppendLine(@"</Relationships>");

        var presXml = new XDocument(
            new XDeclaration("1.0", "UTF-8", "yes"),
            new XElement(P + "presentation",
                new XAttribute(XNamespace.Xmlns + "p", P),
                new XAttribute(XNamespace.Xmlns + "a", A),
                new XAttribute(XNamespace.Xmlns + "r", R),
                new XElement(P + "sldIdLst",
                    Enumerable.Range(1, count).Select(i =>
                        new XElement(P + "sldId",
                            new XAttribute("id", 255 + i),
                            new XAttribute(R + "id", $"rId{i}")))),
                new XElement(P + "sldSz", new XAttribute("cx", slideW), new XAttribute("cy", slideH)),
                new XElement(P + "notesSz", new XAttribute("cx", "6858000"), new XAttribute("cy", "9144000"))));

        var tmpPath = $"{path}.{Guid.NewGuid():N}.tmp";
        try
        {
            using (var fs = new FileStream(tmpPath, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            using (var zip = new ZipArchive(fs, ZipArchiveMode.Create, leaveOpen: false))
            {
                WriteText(zip, "[Content_Types].xml", ctSb.ToString());
                WriteText(zip, "_rels/.rels", rootRels);
                WriteText(zip, "ppt/_rels/presentation.xml.rels", presRelsSb.ToString());

                var presEntry = zip.CreateEntry("ppt/presentation.xml");
                using (var ps = presEntry.Open()) presXml.Save(ps);

                var mediaSeq = 0;
                for (var i = 0; i < count; i++)
                {
                    var n = i + 1;
                    var slide = slides[i];
                    var imageRels = new List<(string Rid, string Target)>();

                    var slideDoc = BuildSlideXml(slide, slideW, slideH, (bytes, fileName) =>
                    {
                        var ext = Path.GetExtension(fileName).TrimStart('.').ToLowerInvariant();
                        if (ext is not ("png" or "jpg" or "jpeg" or "gif" or "bmp")) ext = "png";
                        var mediaName = $"image{++mediaSeq}.{ext}";
                        var entry = zip.CreateEntry($"ppt/media/{mediaName}");
                        using (var ms = entry.Open()) ms.Write(bytes, 0, bytes.Length);
                        var rid = $"rId{imageRels.Count + 2}";
                        imageRels.Add((rid, $"../media/{mediaName}"));
                        return rid;
                    });

                    var slideEntry = zip.CreateEntry($"ppt/slides/slide{n}.xml");
                    using (var ss = slideEntry.Open()) slideDoc.Save(ss);

                    var slideRelSb = new StringBuilder();
                    slideRelSb.AppendLine(@"<?xml version=""1.0"" encoding=""UTF-8"" standalone=""yes""?>");
                    slideRelSb.AppendLine(@"<Relationships xmlns=""http://schemas.openxmlformats.org/package/2006/relationships"">");
                    slideRelSb.AppendLine($@"  <Relationship Id=""rId1"" Type=""http://schemas.openxmlformats.org/officeDocument/2006/relationships/notesSlide"" Target=""../notesSlides/notesSlide{n}.xml""/>");
                    foreach (var (rid, target) in imageRels)
                    {
                        slideRelSb.AppendLine($@"  <Relationship Id=""{rid}"" Type=""http://schemas.openxmlformats.org/officeDocument/2006/relationships/image"" Target=""{target}""/>");
                    }
                    slideRelSb.AppendLine(@"</Relationships>");
                    WriteText(zip, $"ppt/slides/_rels/slide{n}.xml.rels", slideRelSb.ToString());

                    var notesEntry = zip.CreateEntry($"ppt/notesSlides/notesSlide{n}.xml");
                    using (var ns = notesEntry.Open()) BuildNotesXml(slide.Notes).Save(ns);
                }
            }
            File.Move(tmpPath, path, overwrite: true);
        }
        catch
        {
            try { if (File.Exists(tmpPath)) File.Delete(tmpPath); } catch { }
            throw;
        }
    }

    private static XDocument BuildSlideXml(
        PresentationSlide slide,
        long slideW,
        long slideH,
        Func<byte[], string, string> writeMedia)
    {
        var shapes = new List<XElement>();
        var nextId = 2;

        if (slide.HasRichVisuals)
        {
            foreach (var el in slide.VisualElements)
            {
                var x = (long)Math.Round(el.X * slideW);
                var y = (long)Math.Round(el.Y * slideH);
                var cx = Math.Max(10000L, (long)Math.Round(el.W * slideW));
                var cy = Math.Max(10000L, (long)Math.Round(el.H * slideH));

                if (el is SlideImageElement img)
                {
                    var rid = writeMedia(img.ImageBytes, img.FileName);
                    shapes.Add(BuildPictureShape(nextId++, img.AltText, x, y, cx, cy, rid));
                }
                else if (el is SlideTableElement tbl)
                {
                    shapes.Add(BuildTableFrame(nextId++, x, y, cx, cy, tbl.Rows));
                }
                else if (el is SlideTextElement txt)
                {
                    var content = string.Join("\n", txt.Paragraphs.Select(p => p.BulletPrefix + string.Concat(p.Runs.Select(r => r.Text))));
                    var pt = txt.Paragraphs.SelectMany(p => p.Runs).Select(r => r.FontSizePt).FirstOrDefault(18);
                    var bold = txt.Paragraphs.SelectMany(p => p.Runs).Any(r => r.Bold);
                    shapes.Add(BuildTextShape(nextId++, txt.PlaceholderType ?? "TextBox", x, y, cx, cy,
                        content, (int)Math.Clamp(pt * 100, 800, 7200), bold));
                }
            }
        }
        else
        {
            shapes.Add(BuildTextShape(nextId++, "Title 1", slideW / 20, slideH / 15, slideW * 9 / 10, slideH / 6,
                slide.Title, 3200, bold: true));

            if (!string.IsNullOrWhiteSpace(slide.RightColumn))
            {
                shapes.Add(BuildTextShape(nextId++, "Content Left", slideW / 20, slideH * 4 / 15, slideW * 43 / 100, slideH * 19 / 30,
                    slide.Body, 1800, bold: false));
                shapes.Add(BuildTextShape(nextId++, "Content Right", slideW * 52 / 100, slideH * 4 / 15, slideW * 43 / 100, slideH * 19 / 30,
                    slide.RightColumn, 1800, bold: false));
            }
            else if (!string.IsNullOrWhiteSpace(slide.Body))
            {
                shapes.Add(BuildTextShape(nextId++, "Content Placeholder 2", slideW / 20, slideH * 4 / 15, slideW * 9 / 10, slideH * 19 / 30,
                    slide.Body, 2000, bold: false));
            }
        }

        var cSld = new XElement(P + "cSld");
        if (slide.Background?.SolidHex is { Length: 6 } hex)
        {
            cSld.Add(new XElement(P + "bg",
                new XElement(P + "bgPr",
                    new XElement(A + "solidFill",
                        new XElement(A + "srgbClr", new XAttribute("val", hex))))));
        }
        cSld.Add(new XElement(P + "spTree",
            new XElement(P + "nvGrpSpPr",
                new XElement(P + "cNvPr", new XAttribute("id", "1"), new XAttribute("name", "")),
                new XElement(P + "cNvGrpSpPr"),
                new XElement(P + "nvPr")),
            new XElement(P + "grpSpPr"),
            shapes));

        return new XDocument(
            new XDeclaration("1.0", "UTF-8", "yes"),
            new XElement(P + "sld",
                new XAttribute(XNamespace.Xmlns + "p", P),
                new XAttribute(XNamespace.Xmlns + "a", A),
                new XAttribute(XNamespace.Xmlns + "r", R),
                cSld));
    }

    private static XElement BuildPictureShape(int id, string descr, long x, long y, long cx, long cy, string rid) =>
        new(P + "pic",
            new XElement(P + "nvPicPr",
                new XElement(P + "cNvPr", new XAttribute("id", id), new XAttribute("name", $"Image {id}"),
                    string.IsNullOrWhiteSpace(descr) ? null : new XAttribute("descr", descr)),
                new XElement(P + "cNvPicPr", new XElement(A + "picLocks", new XAttribute("noChangeAspect", "1"))),
                new XElement(P + "nvPr")),
            new XElement(P + "blipFill",
                new XElement(A + "blip", new XAttribute(R + "embed", rid)),
                new XElement(A + "stretch", new XElement(A + "fillRect"))),
            new XElement(P + "spPr",
                new XElement(A + "xfrm",
                    new XElement(A + "off", new XAttribute("x", x), new XAttribute("y", y)),
                    new XElement(A + "ext", new XAttribute("cx", cx), new XAttribute("cy", cy))),
                new XElement(A + "prstGeom", new XAttribute("prst", "rect"))));

    private static XElement BuildTableFrame(int id, long x, long y, long cx, long cy, IReadOnlyList<IReadOnlyList<string>> rows)
    {
        var maxCols = Math.Max(1, rows.Max(r => r.Count));
        var colW = cx / maxCols;
        var rowH = Math.Max(228600L, cy / Math.Max(1, rows.Count));

        return new XElement(P + "graphicFrame",
            new XElement(P + "nvGraphicFramePr",
                new XElement(P + "cNvPr", new XAttribute("id", id), new XAttribute("name", $"Table {id}")),
                new XElement(P + "cNvGraphicFramePr", new XElement(A + "graphicFrameLocks", new XAttribute("noGrp", "1"))),
                new XElement(P + "nvPr")),
            new XElement(P + "xfrm",
                new XElement(A + "off", new XAttribute("x", x), new XAttribute("y", y)),
                new XElement(A + "ext", new XAttribute("cx", cx), new XAttribute("cy", cy))),
            new XElement(A + "graphic",
                new XElement(A + "graphicData", new XAttribute("uri", "http://schemas.openxmlformats.org/drawingml/2006/table"),
                    new XElement(A + "tbl",
                        new XElement(A + "tblPr", new XAttribute("firstRow", "1")),
                        new XElement(A + "tblGrid", Enumerable.Range(0, maxCols).Select(_ =>
                            new XElement(A + "gridCol", new XAttribute("w", colW)))),
                        rows.Select(r =>
                            new XElement(A + "tr", new XAttribute("h", rowH),
                                Enumerable.Range(0, maxCols).Select(c =>
                                {
                                    var val = c < r.Count ? r[c] : "";
                                    return new XElement(A + "tc",
                                        new XElement(A + "txBody",
                                            new XElement(A + "bodyPr"),
                                            new XElement(A + "lstStyle"),
                                            new XElement(A + "p",
                                                new XElement(A + "r",
                                                    new XElement(A + "rPr", new XAttribute("lang", "en-US"), new XAttribute("sz", "1300")),
                                                    new XElement(A + "t", val)))));
                                })))))));
    }

    private static XDocument BuildNotesXml(string notes)
    {
        var text = string.IsNullOrWhiteSpace(notes) ? "" : notes;
        return new XDocument(
            new XDeclaration("1.0", "UTF-8", "yes"),
            new XElement(P + "notes",
                new XAttribute(XNamespace.Xmlns + "p", P),
                new XAttribute(XNamespace.Xmlns + "a", A),
                new XElement(P + "cSld",
                    new XElement(P + "spTree",
                        new XElement(P + "nvGrpSpPr",
                            new XElement(P + "cNvPr", new XAttribute("id", "1"), new XAttribute("name", "")),
                            new XElement(P + "cNvGrpSpPr"),
                            new XElement(P + "nvPr")),
                        new XElement(P + "grpSpPr"),
                        BuildTextShape(2, "Notes Placeholder", 685800, 1143000, 5486400, 6858000, text, 1400, bold: false)))));
    }

    private static XElement BuildTextShape(int id, string name, long x, long y, long cx, long cy, string text, int fontSizeHundredths, bool bold)
    {
        var lines = (text ?? "").Replace("\r\n", "\n").Split('\n');
        var paras = lines.Select(line =>
            new XElement(A + "p",
                new XElement(A + "r",
                    new XElement(A + "rPr", new XAttribute("lang", "en-US"), new XAttribute("sz", fontSizeHundredths),
                        bold ? new XAttribute("b", "1") : null),
                    new XElement(A + "t", line))));

        return new XElement(P + "sp",
            new XElement(P + "nvSpPr",
                new XElement(P + "cNvPr", new XAttribute("id", id), new XAttribute("name", name)),
                new XElement(P + "cNvSpPr"),
                new XElement(P + "nvPr")),
            new XElement(P + "spPr",
                new XElement(A + "xfrm",
                    new XElement(A + "off", new XAttribute("x", x), new XAttribute("y", y)),
                    new XElement(A + "ext", new XAttribute("cx", cx), new XAttribute("cy", cy))),
                new XElement(A + "prstGeom", new XAttribute("prst", "rect"))),
            new XElement(P + "txBody",
                new XElement(A + "bodyPr"),
                new XElement(A + "lstStyle"),
                paras));
    }

    private static void WriteText(ZipArchive zip, string name, string content)
    {
        var entry = zip.CreateEntry(name);
        using var sw = new StreamWriter(entry.Open(), new UTF8Encoding(false));
        sw.Write(content);
    }
}
