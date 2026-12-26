using System.Net;
using System.Text;
using System.Text.RegularExpressions;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

internal sealed record AcademicTitleMetadata(
    string Title,
    string StudentName,
    string StudentId = "",
    string Department = "",
    string FacultyOrProgram = "",
    string ProgramYear = "",
    string Institution = "",
    string Course = "",
    string Lecturer = "",
    string DateText = "");

/// <summary>
/// Pure-.NET scholarly citation engine for Makaw Docs Pro: BibTeX parsing &amp; export,
/// APA 7th / MLA 9 / Chicago / IEEE / University Cover formatting, inline citations,
/// bibliography generation, footnote extraction, and academic title page builder.
/// </summary>
internal static partial class CitationFormatterService
{
    private const string BibPrefix = "<!-- makaw:bib=";
    private const string BibSuffix = " -->";

    [GeneratedRegex(@"^@([A-Za-z]+)\s*\{\s*([^,\s]+)\s*,", RegexOptions.Multiline)]
    private static partial Regex BibEntryStartRegex();

    [GeneratedRegex(@"^([A-Za-z0-9_-]+)\s*=\s*", RegexOptions.Multiline)]
    private static partial Regex BibFieldStartRegex();

    [GeneratedRegex(@"\[\^(\d+)\]:\s*(.+)$", RegexOptions.Multiline)]
    private static partial Regex FootnoteDefRegex();

    [GeneratedRegex(@"\[\^e(\d+)\]:\s*(.+)$", RegexOptions.Multiline)]
    private static partial Regex EndnoteDefRegex();

    [GeneratedRegex(@"\[\^c(\d+)\]:\s*(.+)$", RegexOptions.Multiline)]
    private static partial Regex CommentDefRegex();

    [GeneratedRegex(@"^(#{1,4})\s+(.+?)\s*$")]
    private static partial Regex HeadingLineRegex();

    internal static (CitationDocumentState State, string BodyWithoutBibComment) ExtractBibAndBody(string markup)
    {
        var text = (markup ?? "").Replace("\r\n", "\n", StringComparison.Ordinal).Replace('\r', '\n');
        var idx = text.LastIndexOf(BibPrefix, StringComparison.Ordinal);
        if (idx >= 0)
        {
            var end = text.IndexOf(BibSuffix, idx + BibPrefix.Length, StringComparison.Ordinal);
            if (end > idx)
            {
                var b64 = text[(idx + BibPrefix.Length)..end].Trim();
                var stripped = (text[..idx] + text[(end + BibSuffix.Length)..]).TrimEnd();
                try
                {
                    var json = Encoding.UTF8.GetString(Convert.FromBase64String(b64));
                    return (CitationDocumentState.FromJson(json), stripped);
                }
                catch (FormatException) { }
            }
        }
        return (new CitationDocumentState(CitationStyle.Apa7th, []), text);
    }

    internal static string InjectBibComment(CitationDocumentState? state, string body)
    {
        var (_, clean) = ExtractBibAndBody(body);
        if (state is null || state.Entries.Count == 0) return clean;
        var b64 = Convert.ToBase64String(Encoding.UTF8.GetBytes(state.ToJson()));
        return $"{clean.TrimEnd()}\n\n{BibPrefix}{b64}{BibSuffix}";
    }

    internal static IReadOnlyList<BibEntry> ParseBibTeX(string bibtex)
    {
        var src = (bibtex ?? "").Replace("\r\n", "\n", StringComparison.Ordinal);
        var entries = new List<BibEntry>();
        var matches = BibEntryStartRegex().Matches(src);
        for (var i = 0; i < matches.Count; i++)
        {
            var m = matches[i];
            var type = m.Groups[1].Value.Trim().ToLowerInvariant();
            if (type is "comment" or "preamble" or "string") continue;
            var key = m.Groups[2].Value.Trim();
            var start = m.Index + m.Length;
            var limit = i + 1 < matches.Count ? matches[i + 1].Index : src.Length;
            var body = ExtractBalancedBody(src, start, limit);
            var fields = ParseBibFields(body);

            var venue = FirstNonEmpty(fields, "journal", "booktitle", "publisher", "school", "institution");
            entries.Add(new BibEntry(
                Key: key,
                EntryType: type,
                Author: CleanBibValue(FirstNonEmpty(fields, "author", "editor")),
                Title: CleanBibValue(FirstNonEmpty(fields, "title")),
                Year: CleanBibValue(FirstNonEmpty(fields, "year", "date")),
                JournalOrPublisher: CleanBibValue(venue),
                Volume: CleanBibValue(FirstNonEmpty(fields, "volume")),
                Issue: CleanBibValue(FirstNonEmpty(fields, "number", "issue")),
                Pages: CleanBibValue(FirstNonEmpty(fields, "pages")).Replace("--", "–", StringComparison.Ordinal),
                DoiOrUrl: CleanBibValue(FirstNonEmpty(fields, "doi", "url"))));
        }
        return entries;
    }

    internal static string ToBibTeX(IEnumerable<BibEntry> entries)
    {
        var sb = new StringBuilder();
        foreach (var e in entries)
        {
            var kind = string.IsNullOrWhiteSpace(e.EntryType) ? "article" : e.EntryType;
            sb.Append('@').Append(kind).Append('{').Append(e.Key).AppendLine(",");
            if (!string.IsNullOrWhiteSpace(e.Author)) sb.Append("  author = {").Append(e.Author).AppendLine("},");
            if (!string.IsNullOrWhiteSpace(e.Title)) sb.Append("  title = {").Append(e.Title).AppendLine("},");
            if (!string.IsNullOrWhiteSpace(e.JournalOrPublisher))
            {
                var field = kind is "book" ? "publisher" : (kind is "inproceedings" ? "booktitle" : "journal");
                sb.Append("  ").Append(field).Append(" = {").Append(e.JournalOrPublisher).AppendLine("},");
            }
            if (!string.IsNullOrWhiteSpace(e.Year)) sb.Append("  year = {").Append(e.Year).AppendLine("},");
            if (!string.IsNullOrWhiteSpace(e.Volume)) sb.Append("  volume = {").Append(e.Volume).AppendLine("},");
            if (!string.IsNullOrWhiteSpace(e.Issue)) sb.Append("  number = {").Append(e.Issue).AppendLine("},");
            if (!string.IsNullOrWhiteSpace(e.Pages)) sb.Append("  pages = {").Append(e.Pages).AppendLine("},");
            if (!string.IsNullOrWhiteSpace(e.DoiOrUrl))
            {
                var f = e.DoiOrUrl.StartsWith("10.", StringComparison.Ordinal) ? "doi" : "url";
                sb.Append("  ").Append(f).Append(" = {").Append(e.DoiOrUrl).AppendLine("},");
            }
            sb.AppendLine("}");
            sb.AppendLine();
        }
        return sb.ToString().TrimEnd();
    }

    internal static string ExtractPrimaryLastName(string author)
    {
        var authors = SplitAuthors(author);
        return authors.Length > 0 ? ExtractLastName(authors[0]) : "";
    }

    internal static string FormatInlineCitation(BibEntry entry, CitationStyle style, int index = 1, string? page = null)
    {
        if (style == CitationStyle.Ieee) return $"[{Math.Max(1, index)}]";
        var authors = SplitAuthors(entry.Author);
        var lastNames = authors.Select(ExtractLastName).Where(s => s.Length > 0).ToArray();
        var authorLead = lastNames.Length switch
        {
            0 => entry.Key,
            1 => lastNames[0],
            2 => style == CitationStyle.Apa7th ? $"{lastNames[0]} & {lastNames[1]}" : $"{lastNames[0]} and {lastNames[1]}",
            _ => $"{lastNames[0]} et al.",
        };
        var yr = string.IsNullOrWhiteSpace(entry.Year) ? "n.d." : entry.Year;
        var cleanPage = string.IsNullOrWhiteSpace(page) ? "" : page.Trim();
        return style switch
        {
            CitationStyle.Mla9 => cleanPage.Length > 0 ? $"({authorLead} {cleanPage})" : $"({authorLead})",
            CitationStyle.Chicago => cleanPage.Length > 0 ? $"({authorLead} {yr}, {cleanPage})" : $"({authorLead} {yr})",
            _ => cleanPage.Length > 0 ? $"({authorLead}, {yr}, p. {cleanPage})" : $"({authorLead}, {yr})",
        };
    }

    internal static string FormatChicagoFootnote(BibEntry entry, string? page = null)
    {
        var authors = SplitAuthors(entry.Author);
        var noteAuthors = FormatAuthorsInitialsFirst(authors, " and ");
        var title = string.IsNullOrWhiteSpace(entry.Title) ? entry.Key : entry.Title.TrimEnd('.');
        var venue = entry.JournalOrPublisher.Trim();
        var year = string.IsNullOrWhiteSpace(entry.Year) ? "n.d." : entry.Year;
        var cleanPage = string.IsNullOrWhiteSpace(page) ? "" : page.Trim();
        var isBook = string.Equals(entry.EntryType, "book", StringComparison.OrdinalIgnoreCase);

        var sb = new StringBuilder();
        sb.Append($"{noteAuthors}, ");
        if (isBook)
        {
            sb.Append($"*{title}*");
            if (venue.Length > 0) sb.Append($" ({venue}, {year})");
            else sb.Append($" ({year})");
            if (cleanPage.Length > 0) sb.Append($", {cleanPage}");
            sb.Append('.');
        }
        else
        {
            sb.Append($"\"{title},\"");
            if (venue.Length > 0) sb.Append($" *{venue}*");
            if (entry.Volume.Length > 0) sb.Append($" {entry.Volume}");
            if (entry.Issue.Length > 0) sb.Append($", no. {entry.Issue}");
            sb.Append($" ({year})");
            if (cleanPage.Length > 0) sb.Append($": {cleanPage}");
            sb.Append('.');
        }
        return sb.ToString();
    }

    internal static string FormatBibliographyEntry(BibEntry entry, CitationStyle style, int index = 1)
    {
        var authors = SplitAuthors(entry.Author);
        var year = string.IsNullOrWhiteSpace(entry.Year) ? "n.d." : entry.Year;
        var title = string.IsNullOrWhiteSpace(entry.Title) ? entry.Key : entry.Title.TrimEnd('.');
        var venue = entry.JournalOrPublisher.Trim();
        var doiUrl = FormatDoiOrUrl(entry.DoiOrUrl);
        var isBook = string.Equals(entry.EntryType, "book", StringComparison.OrdinalIgnoreCase);

        switch (style)
        {
            case CitationStyle.Ieee:
            {
                var ieeeAuth = FormatAuthorsInitialsFirst(authors, " and ");
                var sb = new StringBuilder($"[{Math.Max(1, index)}] {ieeeAuth}, ");
                if (isBook)
                {
                    sb.Append($"*{title}*");
                    if (venue.Length > 0) sb.Append($", {venue}");
                }
                else
                {
                    sb.Append($"\"{title},\"");
                    if (venue.Length > 0) sb.Append($" *{venue}*");
                }
                if (entry.Volume.Length > 0) sb.Append($", vol. {entry.Volume}");
                if (entry.Issue.Length > 0) sb.Append($", no. {entry.Issue}");
                if (entry.Pages.Length > 0) sb.Append($", pp. {entry.Pages}");
                sb.Append($", {year}.");
                if (doiUrl.Length > 0) sb.Append($" {doiUrl}");
                return sb.ToString();
            }
            case CitationStyle.Mla9:
            {
                var mlaAuth = FormatAuthorsFirstLastTrailing(authors, andWord: "and", invertAllAfterFirst: false);
                var sb = new StringBuilder($"{mlaAuth}. ");
                if (isBook)
                {
                    sb.Append($"*{title}*.");
                    if (venue.Length > 0) sb.Append($" {venue},");
                    sb.Append($" {year}.");
                }
                else
                {
                    sb.Append($"\"{title}.\"");
                    if (venue.Length > 0) sb.Append($" *{venue}*");
                    if (entry.Volume.Length > 0) sb.Append($", vol. {entry.Volume}");
                    if (entry.Issue.Length > 0) sb.Append($", no. {entry.Issue}");
                    sb.Append($", {year}");
                    if (entry.Pages.Length > 0) sb.Append($", pp. {entry.Pages}");
                    sb.Append('.');
                }
                if (doiUrl.Length > 0) sb.Append($" {doiUrl}");
                return sb.ToString();
            }
            case CitationStyle.Chicago:
            {
                var chiAuth = FormatAuthorsFirstLastTrailing(authors, andWord: "and", invertAllAfterFirst: false);
                var sb = new StringBuilder($"{chiAuth}. ");
                if (isBook)
                {
                    sb.Append($"*{title}*.");
                    if (venue.Length > 0) sb.Append($" {venue},");
                    sb.Append($" {year}.");
                }
                else
                {
                    sb.Append($"\"{title}.\"");
                    if (venue.Length > 0) sb.Append($" *{venue}*");
                    if (entry.Volume.Length > 0) sb.Append($" {entry.Volume}");
                    if (entry.Issue.Length > 0) sb.Append($", no. {entry.Issue}");
                    sb.Append($" ({year})");
                    if (entry.Pages.Length > 0) sb.Append($": {entry.Pages}");
                    sb.Append('.');
                }
                if (doiUrl.Length > 0) sb.Append($" {doiUrl}");
                return sb.ToString();
            }
            default: // APA 7th
            {
                var apaAuth = FormatAuthorsApa(authors);
                var titleFmt = isBook ? $"*{title}*" : title;
                var sb = new StringBuilder($"{apaAuth} ({year}). {titleFmt}.");
                if (venue.Length > 0)
                {
                    sb.Append(isBook ? $" {venue}." : $" *{venue}*");
                    if (!isBook)
                    {
                        if (entry.Volume.Length > 0)
                        {
                            sb.Append($", *{entry.Volume}*");
                            if (entry.Issue.Length > 0) sb.Append($"({entry.Issue})");
                        }
                        if (entry.Pages.Length > 0) sb.Append($", {entry.Pages}");
                        sb.Append('.');
                    }
                }
                if (doiUrl.Length > 0) sb.Append($" {doiUrl}");
                return sb.ToString();
            }
        }
    }

    internal static (string BodyWithoutDefs, IReadOnlyList<DocxFootnote> Footnotes) ExtractFootnotes(string markup)
    {
        var (_, withoutBib) = ExtractBibAndBody(markup ?? "");
        var (_, clean) = FolioRichCodec.ExtractLayoutAndBody(withoutBib);
        var list = new List<DocxFootnote>();
        var bodyLines = new List<string>();
        foreach (var rawLine in clean.Split('\n'))
        {
            var trimmedLine = rawLine.Trim();
            var m = FootnoteDefRegex().Match(trimmedLine);
            if (m.Success && int.TryParse(m.Groups[1].Value, out var id))
            {
                list.Add(new DocxFootnote(id, m.Groups[2].Value.Trim()));
                continue;
            }
            var em = EndnoteDefRegex().Match(trimmedLine);
            if (em.Success && int.TryParse(em.Groups[1].Value, out var eid))
            {
                list.Add(new DocxFootnote(eid, em.Groups[2].Value.Trim(), IsEndnote: true));
                continue;
            }
            bodyLines.Add(rawLine);
        }
        return (string.Join('\n', bodyLines).TrimEnd(), list);
    }

    /// <summary>Extracts comment definitions (`[^c1]: Author|text`) from
    /// markup, mirroring <see cref="ExtractFootnotes"/>. Inline markers are
    /// `[^c1]`; the definition line carries `Author|Text` (author optional).</summary>
    internal static (string BodyWithoutDefs, IReadOnlyList<DocxComment> Comments) ExtractComments(string markup)
    {
        var (_, withoutBib) = ExtractBibAndBody(markup ?? "");
        var (_, clean) = FolioRichCodec.ExtractLayoutAndBody(withoutBib);
        var list = new List<DocxComment>();
        var bodyLines = new List<string>();
        foreach (var rawLine in clean.Split('\n'))
        {
            var m = CommentDefRegex().Match(rawLine.Trim());
            if (m.Success && int.TryParse(m.Groups[1].Value, out var id))
            {
                var rest = m.Groups[2].Value.Trim();
                var pipe = rest.IndexOf('|');
                var author = pipe > 0 ? rest[..pipe].Trim() : "Makaw";
                var text = pipe > 0 ? rest[(pipe + 1)..].Trim() : rest;
                if (author.Length == 0) author = "Makaw";
                list.Add(new DocxComment(id, author, text));
            }
            else
            {
                bodyLines.Add(rawLine);
            }
        }
        return (string.Join('\n', bodyLines).TrimEnd(), list);
    }

    internal static string BuildTableOfContentsMarkdown(string markup)
    {
        var (_, clean) = FolioRichCodec.ExtractLayoutAndBody(markup ?? "");
        var sb = new StringBuilder("## Table of Contents\n\n");
        var inCode = false;
        var count = 0;
        foreach (var raw in clean.Split('\n'))
        {
            var trimmed = raw.Trim();
            if (trimmed.StartsWith("```", StringComparison.Ordinal))
            {
                inCode = !inCode;
                continue;
            }
            if (inCode) continue;
            var m = HeadingLineRegex().Match(trimmed);
            if (!m.Success) continue;
            var level = m.Groups[1].Value.Length;
            var title = m.Groups[2].Value.Trim();
            if (title.Equals("Table of Contents", StringComparison.OrdinalIgnoreCase)) continue;
            var indent = new string(' ', (level - 1) * 2);
            sb.AppendLine($"{indent}- **{title}**");
            count++;
        }
        if (count == 0) sb.AppendLine("- *(No headings found — add `#` or `##` headings first)*");
        return sb.ToString().TrimEnd();
    }

    internal static string BuildAcademicTitlePageMarkdown(
        DocScholarlyPreset preset,
        string title,
        string authors,
        string affiliation,
        string course,
        string instructor,
        string dateText) =>
        BuildAcademicTitlePageMarkdown(preset, new AcademicTitleMetadata(
            Title: title,
            StudentName: authors,
            Department: affiliation,
            Course: course,
            Lecturer: instructor,
            DateText: dateText));

    internal static string BuildAcademicTitlePageMarkdown(DocScholarlyPreset preset, AcademicTitleMetadata meta)
    {
        var cleanTitle = string.IsNullOrWhiteSpace(meta.Title) ? "Untitled Manuscript" : meta.Title.Trim();
        var cleanStudent = string.IsNullOrWhiteSpace(meta.StudentName) ? "Author Name" : meta.StudentName.Trim();
        var cleanDate = string.IsNullOrWhiteSpace(meta.DateText)
            ? DateTime.Now.ToString(preset == DocScholarlyPreset.Mla9 ? "d MMMM yyyy" : "MMMM d, yyyy")
            : meta.DateText.Trim();

        var combinedAffiliation = string.Join(", ",
            new[] { meta.Department.Trim(), meta.Institution.Trim() }.Where(s => s.Length > 0 && !meta.Department.Contains(s, StringComparison.OrdinalIgnoreCase)));
        if (string.IsNullOrWhiteSpace(combinedAffiliation))
            combinedAffiliation = string.IsNullOrWhiteSpace(meta.Department) ? meta.Institution.Trim() : meta.Department.Trim();

        var sb = new StringBuilder();
        void AddCenterLine(string text)
        {
            if (string.IsNullOrWhiteSpace(text)) return;
            sb.AppendLine("<!-- align:center -->").AppendLine(text.Trim()).AppendLine();
        }
        void AddNoIndentLine(string text)
        {
            if (string.IsNullOrWhiteSpace(text)) return;
            sb.AppendLine("<!-- no-indent -->").AppendLine(text.Trim()).AppendLine();
        }

        switch (preset)
        {
            case DocScholarlyPreset.Mla9:
                AddNoIndentLine(cleanStudent);
                if (!string.IsNullOrWhiteSpace(meta.Lecturer)) AddNoIndentLine(meta.Lecturer);
                if (!string.IsNullOrWhiteSpace(meta.Course)) AddNoIndentLine(meta.Course);
                AddNoIndentLine(cleanDate);
                sb.AppendLine($"# {cleanTitle}");
                break;

            case DocScholarlyPreset.Chicago:
                sb.AppendLine("<!-- vspace:4 -->").AppendLine();
                sb.AppendLine($"# {cleanTitle}").AppendLine();
                sb.AppendLine("<!-- vspace:5 -->").AppendLine();
                AddCenterLine(cleanStudent);
                if (!string.IsNullOrWhiteSpace(meta.Course)) AddCenterLine(meta.Course);
                if (!string.IsNullOrWhiteSpace(combinedAffiliation)) AddCenterLine(combinedAffiliation);
                if (!string.IsNullOrWhiteSpace(meta.Lecturer)) AddCenterLine(meta.Lecturer);
                AddCenterLine(cleanDate);
                sb.AppendLine("<!-- pagebreak -->");
                break;

            case DocScholarlyPreset.UniversityCover:
                if (!string.IsNullOrWhiteSpace(meta.Institution) && !meta.Department.Contains(meta.Institution.Trim(), StringComparison.OrdinalIgnoreCase))
                    AddCenterLine(meta.Institution.ToUpperInvariant());
                if (!string.IsNullOrWhiteSpace(meta.FacultyOrProgram)) AddCenterLine(meta.FacultyOrProgram);
                if (!string.IsNullOrWhiteSpace(meta.Department)) AddCenterLine(meta.Department);
                if (!string.IsNullOrWhiteSpace(meta.ProgramYear)) AddCenterLine(meta.ProgramYear);
                if (!string.IsNullOrWhiteSpace(meta.Course)) AddCenterLine(meta.Course);
                sb.AppendLine("<!-- vspace:2 -->").AppendLine();
                sb.AppendLine($"# {cleanTitle}").AppendLine();
                sb.AppendLine("<!-- vspace:2 -->").AppendLine();
                AddCenterLine($"Student Name: {cleanStudent}");
                if (!string.IsNullOrWhiteSpace(meta.StudentId)) AddCenterLine($"Matric / Student ID: {meta.StudentId.Trim()}");
                if (!string.IsNullOrWhiteSpace(meta.Lecturer)) AddCenterLine($"Lecturer: {meta.Lecturer.Trim()}");
                AddCenterLine($"Date: {cleanDate}");
                sb.AppendLine("<!-- pagebreak -->");
                break;

            case DocScholarlyPreset.Ieee:
                sb.AppendLine($"# {cleanTitle}").AppendLine();
                var affPart = string.IsNullOrWhiteSpace(combinedAffiliation) ? "" : $" — {combinedAffiliation}";
                AddCenterLine($"{cleanStudent}{affPart}");
                break;

            default: // APA 7th Student Title Page
                sb.AppendLine("<!-- vspace:3 -->").AppendLine();
                sb.AppendLine($"# {cleanTitle}").AppendLine();
                AddCenterLine(cleanStudent);
                if (!string.IsNullOrWhiteSpace(combinedAffiliation)) AddCenterLine(combinedAffiliation);
                if (!string.IsNullOrWhiteSpace(meta.Course)) AddCenterLine(meta.Course);
                if (!string.IsNullOrWhiteSpace(meta.Lecturer)) AddCenterLine(meta.Lecturer);
                AddCenterLine(cleanDate);
                sb.AppendLine("<!-- pagebreak -->").AppendLine();
                sb.AppendLine($"# {cleanTitle}");
                break;
        }

        return sb.ToString().TrimEnd();
    }

    #region Private Helpers
    private static string ExtractBalancedBody(string src, int start, int limit)
    {
        var depth = 1;
        var i = start;
        while (i < limit && depth > 0)
        {
            if (src[i] == '{') depth++;
            else if (src[i] == '}') depth--;
            i++;
        }
        var end = depth == 0 ? i - 1 : limit;
        return end > start ? src[start..end] : "";
    }

    private static Dictionary<string, string> ParseBibFields(string body)
    {
        var dict = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        var i = 0;
        while (i < body.Length)
        {
            while (i < body.Length && (char.IsWhiteSpace(body[i]) || body[i] == ',')) i++;
            if (i >= body.Length) break;
            var nameStart = i;
            while (i < body.Length && (char.IsLetterOrDigit(body[i]) || body[i] is '_' or '-')) i++;
            var name = body[nameStart..i];
            while (i < body.Length && char.IsWhiteSpace(body[i])) i++;
            if (i >= body.Length || body[i] != '=') { i++; continue; }
            i++;
            while (i < body.Length && char.IsWhiteSpace(body[i])) i++;
            if (i >= body.Length) break;

            string val;
            if (body[i] == '{')
            {
                i++;
                val = ExtractBalancedBody(body, i, body.Length);
                var depth = 1;
                while (i < body.Length && depth > 0)
                {
                    if (body[i] == '{') depth++;
                    else if (body[i] == '}') depth--;
                    i++;
                }
            }
            else if (body[i] == '"')
            {
                i++;
                var vStart = i;
                while (i < body.Length && !(body[i] == '"' && body[i - 1] != '\\')) i++;
                val = body[vStart..i];
                if (i < body.Length) i++;
            }
            else
            {
                var vStart = i;
                while (i < body.Length && body[i] != ',' && body[i] != '\n') i++;
                val = body[vStart..i];
            }
            if (name.Length > 0) dict[name] = val.Trim();
        }
        return dict;
    }

    private static string FirstNonEmpty(Dictionary<string, string> fields, params string[] keys)
    {
        foreach (var k in keys)
            if (fields.TryGetValue(k, out var v) && !string.IsNullOrWhiteSpace(v))
                return v;
        return "";
    }

    private static string CleanBibValue(string raw) =>
        Regex.Replace(raw.Replace("{", "", StringComparison.Ordinal).Replace("}", "", StringComparison.Ordinal), @"\s+", " ").Trim();

    private static string[] SplitAuthors(string raw) =>
        string.IsNullOrWhiteSpace(raw)
            ? []
            : raw.Split([" and ", ";"], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);

    private static string ExtractLastName(string author)
    {
        var comma = author.IndexOf(',');
        if (comma > 0) return author[..comma].Trim();
        var parts = author.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        return parts.Length > 0 ? parts[^1].Trim() : author.Trim();
    }

    private static (string First, string Last) SplitFirstLast(string author)
    {
        var comma = author.IndexOf(',');
        if (comma > 0)
            return (author[(comma + 1)..].Trim(), author[..comma].Trim());
        var parts = author.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        if (parts.Length <= 1) return ("", author.Trim());
        return (string.Join(' ', parts[..^1]), parts[^1]);
    }

    private static string FormatInitials(string firstNames)
    {
        if (string.IsNullOrWhiteSpace(firstNames)) return "";
        var parts = firstNames.Split([' ', '-'], StringSplitOptions.RemoveEmptyEntries);
        return string.Join(" ", parts.Select(p => $"{char.ToUpperInvariant(p[0])}."));
    }

    private static string FormatAuthorsApa(string[] authors)
    {
        if (authors.Length == 0) return "Anonymous";
        var formatted = authors.Select(a =>
        {
            var (first, last) = SplitFirstLast(a);
            var ini = FormatInitials(first);
            return ini.Length > 0 ? $"{last}, {ini}" : last;
        }).ToArray();
        return formatted.Length switch
        {
            1 => formatted[0],
            2 => $"{formatted[0]}, & {formatted[1]}",
            <= 20 => $"{string.Join(", ", formatted[..^1])}, & {formatted[^1]}",
            _ => $"{string.Join(", ", formatted[..19])}, ... {formatted[^1]}",
        };
    }

    private static string FormatAuthorsFirstLastTrailing(string[] authors, string andWord, bool invertAllAfterFirst)
    {
        if (authors.Length == 0) return "Anonymous";
        var (f0, l0) = SplitFirstLast(authors[0]);
        var firstEntry = string.IsNullOrWhiteSpace(f0) ? l0 : $"{l0}, {f0}";
        if (authors.Length == 1) return firstEntry;
        if (authors.Length == 2)
        {
            var (f1, l1) = SplitFirstLast(authors[1]);
            var second = invertAllAfterFirst && f1.Length > 0 ? $"{l1}, {f1}" : (f1.Length > 0 ? $"{f1} {l1}" : l1);
            return $"{firstEntry}, {andWord} {second}";
        }
        return $"{firstEntry}, et al";
    }

    private static string FormatAuthorsInitialsFirst(string[] authors, string conj)
    {
        if (authors.Length == 0) return "Anonymous";
        var formatted = authors.Select(a =>
        {
            var (first, last) = SplitFirstLast(a);
            var ini = FormatInitials(first);
            return ini.Length > 0 ? $"{ini} {last}" : last;
        }).ToArray();
        return formatted.Length switch
        {
            1 => formatted[0],
            2 => $"{formatted[0]}{conj}{formatted[1]}",
            _ => $"{string.Join(", ", formatted[..^1])},{conj.TrimStart()} {formatted[^1]}",
        };
    }

    private static string FormatDoiOrUrl(string raw)
    {
        if (string.IsNullOrWhiteSpace(raw)) return "";
        if (raw.StartsWith("10.", StringComparison.Ordinal)) return $"https://doi.org/{raw}";
        return raw;
    }
    #endregion
}
