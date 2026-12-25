using System.IO.Compression;
using System.Net;
using System.Text;
using System.Text.RegularExpressions;
using System.Xml;
using System.Xml.Linq;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

/// <summary>
/// Pure-.NET readers and writers for screenwriting &amp; knowledge-notes formats:
/// Final Draft (.fdx), Fountain (.fountain), Evernote (.enex), InDesign IDML (.idml),
/// Scrivener (.scriv/.scrivx), and Celtx (.celtx).
/// </summary>
internal static class ScriptAndNotesService
{
    private const long MaxExpandedEntryBytes = 32L * 1024 * 1024;

    private static XDocument LoadSafeXml(Stream stream)
    {
        using var xr = XmlReader.Create(stream, new XmlReaderSettings
        {
            DtdProcessing = DtdProcessing.Prohibit,
            XmlResolver = null,
            MaxCharactersInDocument = 32 * 1024 * 1024,
        });
        return XDocument.Load(xr);
    }

    // ---------- 1. Final Draft (.fdx) & Fountain (.fountain) ----------

    internal static string ReadFdxAsFountain(Stream source)
    {
        XDocument doc;
        try { doc = LoadSafeXml(source); }
        catch (Exception ex) when (ex is XmlException or InvalidOperationException)
        {
            throw new ReaderException($"Unable to read Final Draft .fdx XML: {ex.Message}");
        }

        var root = doc.Root ?? throw new ReaderException("Empty .fdx file.");
        var content = root.Element("Content");
        if (content is null) return "";

        var sb = new StringBuilder();
        string? prevType = null;

        foreach (var p in content.Elements("Paragraph"))
        {
            var type = p.Attribute("Type")?.Value?.Trim() ?? "Action";
            var text = string.Concat(p.Elements("Text").Select(t => t.Value));
            if (text.Length == 0 && string.IsNullOrWhiteSpace(p.Value)) continue;
            if (text.Length == 0) text = p.Value;

            if (sb.Length > 0)
            {
                var sameDialogueBlock = prevType is "Character" or "Parenthetical" or "Dialogue" &&
                                        type is "Parenthetical" or "Dialogue";
                sb.Append(sameDialogueBlock ? "\n" : "\n\n");
            }

            switch (type)
            {
                case "Scene Heading":
                    sb.Append(text.Trim().ToUpperInvariant());
                    break;
                case "Character":
                    sb.Append(text.Trim().ToUpperInvariant());
                    break;
                case "Parenthetical":
                {
                    var trimmed = text.Trim();
                    sb.Append(trimmed.StartsWith('(') ? trimmed : $"({trimmed})");
                    break;
                }
                case "Transition":
                {
                    var trimmed = text.Trim().ToUpperInvariant();
                    sb.Append(trimmed.StartsWith('>') ? trimmed : $"> {trimmed}");
                    break;
                }
                case "Centered":
                    sb.Append($">{text.Trim()}<");
                    break;
                default:
                    sb.Append(text.TrimEnd());
                    break;
            }
            prevType = type;
        }

        return sb.ToString();
    }

    internal static void SaveFdx(string path, string fountainText)
    {
        if (FileExclusionFilter.ShouldExclude(path))
            throw new ReaderException("Destination path is excluded by Makaw privacy rules.");

        var normalized = (fountainText ?? "").Replace("\r\n", "\n", StringComparison.Ordinal).Replace('\r', '\n');
        var lines = normalized.Split('\n');
        var contentEl = new XElement("Content");

        var inDialogue = false;
        for (var i = 0; i < lines.Length; i++)
        {
            var line = lines[i];
            var trim = line.Trim();
            if (trim.Length == 0)
            {
                inDialogue = false;
                continue;
            }

            string pType;
            string pText = trim;

            if (trim.StartsWith("INT.", StringComparison.OrdinalIgnoreCase) ||
                trim.StartsWith("EXT.", StringComparison.OrdinalIgnoreCase) ||
                trim.StartsWith("EST.", StringComparison.OrdinalIgnoreCase) ||
                trim.StartsWith("INT./EXT.", StringComparison.OrdinalIgnoreCase) ||
                trim.StartsWith("I/E", StringComparison.OrdinalIgnoreCase) ||
                (trim.StartsWith('.') && !trim.StartsWith("..", StringComparison.Ordinal)))
            {
                pType = "Scene Heading";
                pText = trim.StartsWith('.') ? trim[1..].Trim() : trim;
                inDialogue = false;
            }
            else if (trim.StartsWith('>') && trim.EndsWith('<') && trim.Length > 2)
            {
                pType = "Centered";
                pText = trim[1..^1].Trim();
                inDialogue = false;
            }
            else if (trim.StartsWith('>') || Regex.IsMatch(trim, @"^[A-Z0-9\s]+TO:$"))
            {
                pType = "Transition";
                pText = trim.TrimStart('>').Trim();
                inDialogue = false;
            }
            else if (inDialogue && trim.StartsWith('(') && trim.EndsWith(')'))
            {
                pType = "Parenthetical";
            }
            else if (inDialogue)
            {
                pType = "Dialogue";
            }
            else if (IsFountainCharacterCue(trim, i + 1 < lines.Length ? lines[i + 1].Trim() : ""))
            {
                pType = "Character";
                pText = trim.TrimStart('@');
                inDialogue = true;
            }
            else
            {
                pType = "Action";
                inDialogue = false;
            }

            contentEl.Add(new XElement("Paragraph",
                new XAttribute("Type", pType),
                new XElement("Text", pText)));
        }

        var doc = new XDocument(
            new XDeclaration("1.0", "UTF-8", "no"),
            new XElement("FinalDraft",
                new XAttribute("DocumentType", "Script"),
                new XAttribute("Template", "No"),
                new XAttribute("Version", "5"),
                contentEl));

        AtomicWriteText(path, doc.Declaration + Environment.NewLine + doc.ToString(SaveOptions.None));
    }

    private static bool IsFountainCharacterCue(string line, string nextLine)
    {
        if (string.IsNullOrWhiteSpace(nextLine)) return false;
        if (line.StartsWith('@')) return true;
        if (line.Length is < 2 or > 48) return false;
        var hasLetter = line.Any(char.IsLetter);
        return hasLetter && line == line.ToUpperInvariant() && !line.EndsWith(':') && !line.StartsWith('#');
    }

    internal static void SaveFountain(string path, string content)
    {
        if (FileExclusionFilter.ShouldExclude(path))
            throw new ReaderException("Destination path is excluded by Makaw privacy rules.");
        AtomicWriteText(path, content ?? "");
    }

    // ---------- 2. Evernote Export (.enex) ----------

    internal static string ReadEnexAsMarkup(Stream source)
    {
        XDocument doc;
        try { doc = LoadSafeXml(source); }
        catch (Exception ex) when (ex is XmlException or InvalidOperationException)
        {
            throw new ReaderException($"Unable to read Evernote .enex XML: {ex.Message}");
        }

        var root = doc.Root ?? throw new ReaderException("Empty .enex export.");
        var notes = root.Elements("note").ToArray();
        if (notes.Length == 0) return "# Empty Evernote Export\n";

        var sb = new StringBuilder();
        foreach (var note in notes)
        {
            var title = note.Element("title")?.Value?.Trim();
            sb.AppendLine($"# {(string.IsNullOrEmpty(title) ? "Untitled Note" : title)}");
            var tags = note.Elements("tag").Select(t => t.Value.Trim()).Where(t => t.Length > 0).ToArray();
            if (tags.Length > 0) sb.AppendLine($"_Tags: {string.Join(", ", tags)}_");
            sb.AppendLine();

            var contentXml = note.Element("content")?.Value ?? "";
            if (contentXml.Length > 0)
            {
                var converted = ConvertEnNoteMarkup(contentXml);
                sb.AppendLine(converted);
            }
            sb.AppendLine();
        }
        return sb.ToString().TrimEnd();
    }

    private static string ConvertEnNoteMarkup(string enNoteXml)
    {
        var cleaned = Regex.Replace(enNoteXml, @"<!DOCTYPE[^>]*>", "", RegexOptions.IgnoreCase);
        cleaned = Regex.Replace(cleaned, @"<\?xml[^>]*\?>", "", RegexOptions.IgnoreCase);
        cleaned = cleaned.Replace("<en-todo checked=\"true\"/>", "- [x] ", StringComparison.OrdinalIgnoreCase)
                         .Replace("<en-todo checked=\"true\" />", "- [x] ", StringComparison.OrdinalIgnoreCase)
                         .Replace("<en-todo/>", "- [ ] ", StringComparison.OrdinalIgnoreCase)
                         .Replace("<en-todo />", "- [ ] ", StringComparison.OrdinalIgnoreCase);

        var blocks = TechnicalMarkupService.BuildPreviewBlocks("html", cleaned);
        var sb = new StringBuilder();
        foreach (var b in blocks)
        {
            sb.AppendLine(b.Kind switch
            {
                PdfExportBlockKind.Heading1 => $"# {b.Text}",
                PdfExportBlockKind.Heading2 => $"## {b.Text}",
                PdfExportBlockKind.Heading3 => $"### {b.Text}",
                PdfExportBlockKind.ListItem => b.Text.StartsWith("- [", StringComparison.Ordinal) ? b.Text : $"- {b.Text}",
                PdfExportBlockKind.Callout => $"> {b.Text}",
                _ => b.Text,
            });
        }
        return sb.ToString().Trim();
    }

    internal static void SaveEnex(string path, string markup)
    {
        if (FileExclusionFilter.ShouldExclude(path))
            throw new ReaderException("Destination path is excluded by Makaw privacy rules.");

        var normalized = (markup ?? "").Replace("\r\n", "\n", StringComparison.Ordinal).Replace('\r', '\n');
        var lines = normalized.Split('\n');
        var notes = new List<(string Title, List<string> Tags, List<string> Body)>();
        string curTitle = "Untitled Note";
        var curTags = new List<string>();
        var curBody = new List<string>();
        var seenHeading = false;

        foreach (var line in lines)
        {
            if (line.StartsWith("# ", StringComparison.Ordinal))
            {
                if (seenHeading || curBody.Count > 0)
                    notes.Add((curTitle, curTags, curBody));
                curTitle = line[2..].Trim();
                curTags = [];
                curBody = [];
                seenHeading = true;
                continue;
            }
            var tm = Regex.Match(line.Trim(), @"^_Tags:\s*(.+)_$");
            if (tm.Success)
            {
                curTags.AddRange(tm.Groups[1].Value.Split(',').Select(t => t.Trim()).Where(t => t.Length > 0));
                continue;
            }
            curBody.Add(line);
        }
        notes.Add((curTitle, curTags, curBody));

        var stamp = DateTimeOffset.UtcNow.ToString("yyyyMMddTHHmmssZ");
        var root = new XElement("en-export",
            new XAttribute("export-date", stamp),
            new XAttribute("application", "Makaw"),
            new XAttribute("version", "3.10.0"));

        foreach (var (title, tags, body) in notes)
        {
            var bodyHtml = new StringBuilder();
            bodyHtml.Append("<?xml version=\"1.0\" encoding=\"UTF-8\"?>");
            bodyHtml.Append("<en-note>");
            foreach (var raw in body)
            {
                var trim = raw.TrimEnd();
                if (trim.Length == 0) { bodyHtml.Append("<div><br/></div>"); continue; }
                if (trim.StartsWith("- [x] ", StringComparison.OrdinalIgnoreCase))
                    bodyHtml.Append($"<div><en-todo checked=\"true\"/>{WebUtility.HtmlEncode(trim[6..])}</div>");
                else if (trim.StartsWith("- [ ] ", StringComparison.OrdinalIgnoreCase))
                    bodyHtml.Append($"<div><en-todo checked=\"false\"/>{WebUtility.HtmlEncode(trim[6..])}</div>");
                else if (trim.StartsWith("## ", StringComparison.Ordinal))
                    bodyHtml.Append($"<h2>{WebUtility.HtmlEncode(trim[3..])}</h2>");
                else if (trim.StartsWith("### ", StringComparison.Ordinal))
                    bodyHtml.Append($"<h3>{WebUtility.HtmlEncode(trim[4..])}</h3>");
                else
                    bodyHtml.Append($"<div>{WebUtility.HtmlEncode(trim)}</div>");
            }
            bodyHtml.Append("</en-note>");

            var noteEl = new XElement("note",
                new XElement("title", title),
                new XElement("content", new XCData(bodyHtml.ToString())),
                new XElement("created", stamp),
                new XElement("updated", stamp));
            foreach (var tag in tags) noteEl.Add(new XElement("tag", tag));
            root.Add(noteEl);
        }

        var doc = new XDocument(new XDeclaration("1.0", "UTF-8", null), root);
        AtomicWriteText(path, doc.Declaration + Environment.NewLine + doc.ToString());
    }

    // ---------- 3. InDesign Markup (.idml), Celtx (.celtx), Scrivener (.scriv) ----------

    internal static string ReadIdmlAsMarkup(Stream source)
    {
        using var zip = new ZipArchive(source, ZipArchiveMode.Read, leaveOpen: true);
        var stories = zip.Entries
            .Where(e => e.FullName.StartsWith("Stories/Story_", StringComparison.OrdinalIgnoreCase) &&
                        e.FullName.EndsWith(".xml", StringComparison.OrdinalIgnoreCase) &&
                        e.Length <= MaxExpandedEntryBytes)
            .OrderBy(e => e.FullName, NaturalSortComparer.Instance)
            .ToArray();

        if (stories.Length == 0)
            throw new ReaderException("No Story XML entries were found inside this IDML package.");

        var sb = new StringBuilder();
        foreach (var entry in stories)
        {
            using var es = entry.Open();
            var xdoc = LoadSafeXml(es);
            var contents = xdoc.Descendants()
                .Where(e => e.Name.LocalName == "Content")
                .Select(e => e.Value.Trim())
                .Where(v => v.Length > 0)
                .ToArray();
            if (contents.Length == 0) continue;
            foreach (var line in contents) sb.AppendLine(line);
            sb.AppendLine();
        }
        return sb.ToString().TrimEnd();
    }

    internal static string ReadCeltxAsFountain(Stream source)
    {
        using var zip = new ZipArchive(source, ZipArchiveMode.Read, leaveOpen: true);
        var scriptEntry = zip.Entries
            .FirstOrDefault(e => e.Name.EndsWith(".html", StringComparison.OrdinalIgnoreCase) &&
                                 e.Name.Contains("script", StringComparison.OrdinalIgnoreCase) &&
                                 e.Length <= MaxExpandedEntryBytes)
            ?? zip.Entries.FirstOrDefault(e => e.Name.EndsWith(".html", StringComparison.OrdinalIgnoreCase) && e.Length <= MaxExpandedEntryBytes);

        if (scriptEntry is null)
            throw new ReaderException("No readable script HTML entry found inside this .celtx project.");

        string html;
        using (var sr = new StreamReader(scriptEntry.Open(), Encoding.UTF8, detectEncodingFromByteOrderMarks: true))
            html = sr.ReadToEnd();

        var sb = new StringBuilder();
        foreach (Match m in Regex.Matches(html, @"<p\b([^>]*)>([\s\S]*?)</p>", RegexOptions.IgnoreCase))
        {
            var attrs = m.Groups[1].Value.ToLowerInvariant();
            var text = Regex.Replace(m.Groups[2].Value, @"<[^>]+>", " ");
            text = Regex.Replace(WebUtility.HtmlDecode(text), @"\s+", " ").Trim();
            if (text.Length == 0) continue;

            if (attrs.Contains("sceneheading", StringComparison.Ordinal))
                sb.AppendLine().AppendLine(text.ToUpperInvariant());
            else if (attrs.Contains("character", StringComparison.Ordinal))
                sb.AppendLine().AppendLine(text.ToUpperInvariant());
            else if (attrs.Contains("dialog", StringComparison.Ordinal))
                sb.AppendLine(text);
            else if (attrs.Contains("parenthetical", StringComparison.Ordinal))
                sb.AppendLine(text.StartsWith('(') ? text : $"({text})");
            else if (attrs.Contains("transition", StringComparison.Ordinal))
                sb.AppendLine().AppendLine($"> {text.ToUpperInvariant()}");
            else
                sb.AppendLine().AppendLine(text);
        }

        if (sb.Length == 0)
        {
            var fallback = TechnicalMarkupService.BuildPreviewBlocks("html", html);
            foreach (var b in fallback) sb.AppendLine(b.Text);
        }
        return sb.ToString().Trim();
    }

    internal static string ReadScrivAsMarkup(string path)
    {
        if (File.Exists(path))
        {
            var ext = Path.GetExtension(path).ToLowerInvariant();
            if (ext == ".scrivx")
            {
                var doc = LoadSafeXml(File.OpenRead(path));
                return ExtractScrivxBinderOutline(doc);
            }

            // Zipped .scriv backup or XML binder
            using var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
            Span<byte> hdr = stackalloc byte[4];
            var hdrRead = fs.Read(hdr);
            if (hdrRead == 4 && FolioFormatRegistry.LooksLikeZip(hdr))
            {
                fs.Position = 0;
                using var zip = new ZipArchive(fs, ZipArchiveMode.Read, leaveOpen: false);
                var sb = new StringBuilder();
                var binder = zip.Entries.FirstOrDefault(e => e.Name.EndsWith(".scrivx", StringComparison.OrdinalIgnoreCase));
                if (binder is not null)
                {
                    using var bs = binder.Open();
                    sb.AppendLine(ExtractScrivxBinderOutline(LoadSafeXml(bs)));
                }
                foreach (var item in zip.Entries
                    .Where(e => e.FullName.Contains("Files/", StringComparison.OrdinalIgnoreCase) &&
                                (e.Name.EndsWith(".rtf", StringComparison.OrdinalIgnoreCase) || e.Name.EndsWith(".txt", StringComparison.OrdinalIgnoreCase)) &&
                                e.Length <= MaxExpandedEntryBytes)
                    .OrderBy(e => e.FullName, NaturalSortComparer.Instance)
                    .Take(25))
                {
                    using var s = item.Open();
                    var ms = new MemoryStream();
                    s.CopyTo(ms);
                    ms.Position = 0;
                    sb.AppendLine($"\n## {Path.GetFileNameWithoutExtension(item.Name)}");
                    sb.AppendLine(LegacyOfficeReader.ReadLegacyDocOrRtfAsMarkup(item.Name, ms));
                }
                return sb.ToString().Trim();
            }

            fs.Position = 0;
            return ExtractScrivxBinderOutline(LoadSafeXml(fs));
        }

        if (Directory.Exists(path))
        {
            var sb = new StringBuilder($"# {Path.GetFileName(path)}\n\n");
            var scrivx = Directory.EnumerateFiles(path, "*.scrivx", SearchOption.TopDirectoryOnly).FirstOrDefault();
            if (scrivx is not null)
            {
                using var fs = File.OpenRead(scrivx);
                sb.AppendLine(ExtractScrivxBinderOutline(LoadSafeXml(fs)));
            }
            var dataDocs = Path.Combine(path, "Files", "Data");
            var docsDir = Directory.Exists(dataDocs) ? dataDocs : path;
            foreach (var f in Directory.EnumerateFiles(docsDir, "*.rtf", SearchOption.AllDirectories).Take(25))
            {
                if (FileExclusionFilter.ShouldExclude(f)) continue;
                using var fs = File.OpenRead(f);
                sb.AppendLine($"\n## {Path.GetFileNameWithoutExtension(Path.GetDirectoryName(f) ?? f)}");
                sb.AppendLine(LegacyOfficeReader.ReadLegacyDocOrRtfAsMarkup(Path.GetFileName(f), fs));
            }
            return sb.ToString().Trim();
        }

        throw new ReaderException("Scrivener project file or folder could not be found.");
    }

    private static string ExtractScrivxBinderOutline(XDocument doc)
    {
        var sb = new StringBuilder("# Scrivener Binder\n\n");
        var items = doc.Root?.Element("Binder")?.Descendants("BinderItem") ?? [];
        foreach (var item in items)
        {
            var title = item.Element("Title")?.Value?.Trim();
            if (!string.IsNullOrEmpty(title)) sb.AppendLine($"- {title}");
        }
        return sb.ToString().TrimEnd();
    }

    private static void AtomicWriteText(string path, string text)
    {
        var dir = Path.GetDirectoryName(path) ?? ".";
        Directory.CreateDirectory(dir);
        var tmp = Path.Combine(dir, $".makaw-tmp-{Guid.NewGuid():N}");
        File.WriteAllText(tmp, text, new UTF8Encoding(false));
        File.Move(tmp, path, overwrite: true);
    }
}
